import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart' hide Order;
import 'package:flutter/foundation.dart' hide Category;
import 'package:shared_preferences/shared_preferences.dart';

import '../models.dart';
import 'crash_reporter.dart';
import 'image_store.dart';
import 'local_db.dart';
import 'order_retry_queue.dart';
import 'pull_cursor.dart';

/// One document that could not be synced. Intentionally carries only an
/// entity type, a LOCAL id and a sanitized reason - never customer data.
class SyncFailure {
  final String entity;
  final String id;
  final String reason;
  final DateTime at;

  const SyncFailure({
    required this.entity,
    required this.id,
    required this.reason,
    required this.at,
  });

  String get label => '$entity $id: $reason';
}

/// Outcome of one conditional write: either we wrote, or a newer remote
/// version was found (and its data should be adopted locally instead).
class _WriteOutcome {
  final Map<String, dynamic>? remote;
  const _WriteOutcome({this.remote});
}

/// One pending item-document write (data == null means delete).
class _ItemOp {
  final DocumentReference<Map<String, dynamic>> ref;
  final Map<String, dynamic>? data;
  final int bytes;
  const _ItemOp(this.ref, this.data, this.bytes);
}

/// Outcome of applying ONE pulled order document.
enum _OrderApplyResult { applied, incomplete }

/// Offline-first sync engine.
///
/// - All writes go to SQLite immediately (marked dirty).
/// - `schedule()` pushes dirty rows to Firestore ~3s after a change.
/// - A background loop pushes/pulls every 2 minutes and on app start.
/// - Deletes sync as `deleted: true` docs; other devices keep a local
///   tombstone so Recently Deleted can restore accidental deletes.
///
/// Every document is handled on its own: one rejected write can never
/// stop the rest of the batch. Failures are shown in the SyncPill and
/// reported to Crashlytics with `feature: 'sync'` and sanitized details.
class SyncService extends ChangeNotifier {
  SyncService._();
  static final SyncService I = SyncService._();

  String? _vendorId;
  Timer? _debounce;
  Timer? _loop;

  /// Early retries of a failing FIRST sync (see run's finally block).
  Timer? _quickRetry;
  int _firstSyncRetries = 0;

  /// Watchdog for the CURRENT run (see [stuckAfter]).
  Timer? _watchdog;

  /// Identifies the current run. A wedged run that was released by the
  /// watchdog / a manual retry must NOT touch the state of a newer run
  /// when its late `finally` eventually executes.
  int _runToken = 0;

  /// Token of the run currently doing work (null while idle). Used by
  /// [_noteProgress] to re-arm the watchdog after every row/page so a
  /// LONG but healthy full re-pull is never mistaken for a wedged one.
  int? _activeRunToken;

  /// When the watchdog was last (re)armed - throttles the per-row
  /// heartbeat so a 1000-row push does not create 1000 Timers.
  DateTime? _watchdogArmedAt;

  bool syncing = false;

  /// When the current run started (null while idle). A run that never
  /// finishes used to leave `syncing` true forever, which disabled the
  /// sync button and blocked every later run - the "sync stopped and the
  /// button does nothing" state after long inactivity.
  DateTime? runStartedAt;

  /// A run older than this is treated as wedged (a Firestore request
  /// stuck on a half-open connection). The pill becomes tappable again
  /// ("taking too long - tap to retry") and an automatic retry follows,
  /// so the sync button can never stay disabled forever.
  static const Duration stuckAfter = Duration(minutes: 2);

  /// True while a run is active and still within [stuckAfter].
  bool get runActive => syncing && !runStuck;

  /// True when the engine has been "syncing" for too long.
  bool get runStuck =>
      syncing &&
      runStartedAt != null &&
      DateTime.now().difference(runStartedAt!) >= stuckAfter;

  DateTime? lastSyncAt;
  void Function()? onSyncDone;

  /// Rows that still have to be pushed. Updated after every run and
  /// shown by the SyncPill - a permanently failing push (offline for
  /// hours, a rejected write) is now VISIBLE instead of silently
  /// retried forever.
  int pendingCount = 0;

  /// True when the last run could not push everything.
  bool lastPushFailed = false;

  /// Bumped only when a pull actually applied a changed document. The
  /// home shell watches this instead of reloading all providers after
  /// every sync tick (which used to re-read 1000 photos for nothing).
  int dataRevision = 0;

  /// Failures from the latest run, newest last. Capped so a long offline
  /// streak cannot grow the list without bound.
  final List<SyncFailure> _failures = <SyncFailure>[];
  List<SyncFailure> get failures => List.unmodifiable(_failures);
  List<String> get failedItems =>
      _failures.map((f) => f.label).toList(growable: false);

  void clearFailures() {
    _failures.clear();
    notifyListeners();
  }

  // Cursor keys. New names on purpose: the old lastPull_* values were
  // CLIENT-clock milliseconds and must never be compared with server
  // Timestamp values. They are deleted by the one-time migration below.
  static const _repullDoneKey = 'sync_full_repull_v2_done';

  /// Last time an empty local catalog triggered a full re-pull. Prevents
  /// a genuinely empty vendor account from re-reading the cloud on every
  /// 2-minute tick while still recovering immediately after data loss.
  static const emptyRepullKey = 'sync_empty_repull_at';
  static const _catCursorKey = 'lastSync_categories';
  static const _subCursorKey = 'lastSync_subcategories';
  static const _prodCursorKey = 'lastSync_products';
  static const _orderCursorKey = 'lastSync_orders';

  // Legacy fallback cursors: docs written by OLD app versions have no
  // `syncedAt` at all and are invisible to the cursor queries above.
  // They are re-read through `where('syncedAt', isNull: true)` ordered by
  // their client-clock `updatedAt` instead, with their own cursors.
  static const _catLegacyCursorKey = 'lastSyncNull_categories';
  static const _subLegacyCursorKey = 'lastSyncNull_subcategories';
  static const _prodLegacyCursorKey = 'lastSyncNull_products';
  static const _orderLegacyCursorKey = 'lastSyncNull_orders';

  /// All cursor / migration keys, so a vendor switch can reset them
  /// (the retry queue too: its order ids belong to the previous vendor).
  static const cursorKeys = [
    _repullDoneKey,
    _catCursorKey,
    _subCursorKey,
    _prodCursorKey,
    _orderCursorKey,
    _catLegacyCursorKey,
    _subLegacyCursorKey,
    _prodLegacyCursorKey,
    _orderLegacyCursorKey,
    OrderRetryQueue.storeKey,
  ];

  String? get vendorId => _vendorId;

  void attach(String uid) {
    final sameVendor = _vendorId == uid;
    if (sameVendor && _loop != null && !runStuck) return;
    if (!sameVendor) {
      // A different vendor: abandon any run that belonged to the previous
      // one instead of letting its guard swallow the new attach.
      _firstSyncRetries = 0;
      _runToken++;
      _activeRunToken = null;
      _watchdog?.cancel();
      _watchdog = null;
      syncing = false;
      runStartedAt = null;
    }
    _vendorId = uid;
    _loop?.cancel();
    _loop = Timer.periodic(const Duration(seconds: 120), (_) => run());
    // If a run of THIS vendor is wedged, attach must release it too.
    run(force: runStuck);
  }

  void detach() {
    _vendorId = null;
    _loop?.cancel();
    _loop = null;
    _debounce?.cancel();
    _quickRetry?.cancel();
    _quickRetry = null;
    _watchdog?.cancel();
    _watchdog = null;
    // Invalidate any in-flight run: its late finally must not re-enable
    // the engine for the NEXT vendor or overwrite the idle state.
    _runToken++;
    _activeRunToken = null;
    syncing = false;
    runStartedAt = null;
    _firstSyncRetries = 0;
    notifyListeners();
  }

  /// Hard stop for account deletion: cancels the loop and the debounce,
  /// then DRAINS any in-flight run to completion before returning. Called
  /// BEFORE AccountDeletionService removes the cloud data - a run that is
  /// still pushing while documents are being deleted would re-create them
  /// (a push writes every dirty row it read, whether or not the doc still
  /// exists remotely).
  ///
  /// `run()` sets `syncing` synchronously at its start, so by the time we
  /// poll, a run that started before is already visible; a timer that has
  /// not fired yet is cancelled and can never start.
  ///
  /// The drain is BOUNDED: a wedged request must not hang account
  /// deletion forever. After 30s the run is invalidated instead.
  Future<void> shutdown() async {
    _vendorId = null;
    _loop?.cancel();
    _loop = null;
    _debounce?.cancel();
    _quickRetry?.cancel();
    _quickRetry = null;
    _watchdog?.cancel();
    _watchdog = null;
    final deadline = DateTime.now().add(const Duration(seconds: 30));
    while (syncing && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    _runToken++;
    _activeRunToken = null;
    syncing = false;
    runStartedAt = null;
    notifyListeners();
  }

  void schedule() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(seconds: 3), () => run());
  }

  // ------------------------------------------------------------------
  // Failure reporting (no customer personal data)
  // ------------------------------------------------------------------

  /// Only the exception TYPE / Firestore error CODE is ever reported.
  /// Never e.toString(): Firestore errors can contain document paths and
  /// app errors can contain shop names, cities, mobiles or notes.
  String _safeReason(Object e) {
    if (e is FirebaseException) return e.code;
    final type = e.runtimeType.toString();
    return type.length > 48 ? type.substring(0, 48) : type;
  }

  Future<void> _report(String entity, String id, Object e, StackTrace stack) async {
    final reason = _safeReason(e);
    _failures.add(SyncFailure(
      entity: entity,
      id: id,
      reason: reason,
      at: DateTime.now(),
    ));
    if (_failures.length > 60) _failures.removeAt(0);
    await CrashReporter.record(
      Exception('sync $entity failed: $reason'),
      stack,
      feature: 'sync',
      silent: true,
    );
  }

  Future<void> _reportStage(String stage, Object e, StackTrace stack) =>
      _report('sync stage', stage, e, stack);

  int _remoteUpdatedAt(Map<String, dynamic>? d) {
    final v = d?['updatedAt'];
    return v is num ? v.toInt() : 0;
  }

  /// True when the map carries a real photo payload.
  bool _hasPhoto(Map<String, dynamic>? d) {
    final b = d?['photoBase64'];
    return b is String && b.isNotEmpty;
  }

  /// Server-assigned sync cursor in milliseconds. Old documents written
  /// before syncedAt existed return 0 and are covered by the one-time
  /// full re-pull.
  /// Page size for every pull query. Line items are fetched per order,
  /// so orders use a smaller page to bound one run's work.
  static const int _pullPageSize = 100;
  static const int _orderPageSize = 25;

  int _syncedAtUs(Map<String, dynamic>? d) {
    final v = d?['syncedAt'];
    if (v is Timestamp) return v.microsecondsSinceEpoch;
    if (v is DateTime) return v.microsecondsSinceEpoch;
    if (v is num) return v.toInt() * 1000; // legacy int (ms)
    return 0; // legacy doc with no syncedAt at all
  }

  bool _cursorAfter(PullCursor a, PullCursor b) => a.after(b);

  PullCursor? _readPullCursor(SharedPreferences prefs, String key) =>
      decodePullCursor(prefs.get(key));

  Future<void> _writePullCursor(
          SharedPreferences prefs, String key, PullCursor c) =>
      prefs.setString(key, encodePullCursor(c));

  /// Cursor value of one document: `updatedAt` (client ms) for the
  /// legacy fallback pass, `syncedAt` (server µs) otherwise.
  int _docCursorUs(bool legacy, Map<String, dynamic>? d) => legacy
      ? (((d?['updatedAt'] as num?) ?? 0).toInt()) * 1000
      : _syncedAtUs(d);

  /// One page of the pull query.
  ///
  /// - [fullRepull] must NOT filter/order by syncedAt: legacy documents
  ///   without that field would be invisible. Order by document id only.
  /// - [legacy] (mutually exclusive with fullRepull) reads the documents
  ///   OLD app versions still write: no `syncedAt` at all. They are
  ///   matched with an isNull filter and ordered by `updatedAt`, with a
  ///   lookback window so a lagging client clock cannot hide a doc.
  /// - Otherwise: ordered by `syncedAt` + document id, strict startAfter.
  Query<Map<String, dynamic>> _pullPageQuery(
    Query<Map<String, dynamic>> col,
    bool fullRepull,
    PullCursor? cursor,
    int pageSize, {
    bool legacy = false,
  }) {
    if (legacy) {
      final ordered = col
          .where('syncedAt', isNull: true)
          .orderBy('updatedAt')
          .orderBy(FieldPath.documentId);
      final startAfter = legacyFallbackStartAfter(cursor);
      return (cursor == null
              ? ordered
              : ordered.startAfter(startAfter))
          .limit(pageSize);
    }
    final ordered = fullRepull
        ? col.orderBy(FieldPath.documentId)
        : col.orderBy('syncedAt').orderBy(FieldPath.documentId);
    final c = cursor == null
        ? ordered
        : fullRepull
            ? ordered.startAfter(<Object?>[cursor.id])
            : ordered.startAfter(<Object?>[
                Timestamp.fromMicrosecondsSinceEpoch(cursor.us),
                cursor.id,
              ]);
    return c.limit(pageSize);
  }

  // ------------------------------------------------------------------
  // Run
  // ------------------------------------------------------------------

  Future<void> run({bool force = false}) async {
    final uid = _vendorId;
    if (uid == null) return;
    // A wedged run may be released by a manual retry/attach, but a
    // NORMAL run in progress is never overlapped.
    if (syncing && !(force && runStuck)) return;

    final token = ++_runToken;
    _activeRunToken = token;
    _watchdogFired = false;
    syncing = true;
    runStartedAt = DateTime.now();
    _failures.clear();
    notifyListeners();

    _armWatchdog(token);

    var pushFailed = false;
    try {
      // Each stage is isolated: one failing collection must not stop
      // the others from being pushed or pulled.
      try {
        await _pushCategories(uid);
        _noteProgress();
      } catch (e, s) {
        pushFailed = true;
        await _reportStage('categories', e, s);
      }
      try {
        await _pushSubcategories(uid);
        _noteProgress();
      } catch (e, s) {
        pushFailed = true;
        await _reportStage('subcategories', e, s);
      }
      try {
        await _pushProducts(uid);
        _noteProgress();
      } catch (e, s) {
        pushFailed = true;
        await _reportStage('products', e, s);
      }
      try {
        await _pushOrders(uid);
        _noteProgress();
      } catch (e, s) {
        pushFailed = true;
        await _reportStage('orders', e, s);
      }
      try {
        await _pull(uid);
        _noteProgress();
      } catch (e, s) {
        // Offline / Firebase unreachable: keep calm, retry on next cycle.
        await _reportStage('pull', e, s);
      }
      lastPushFailed = pushFailed || _failures.isNotEmpty;
      if (!lastPushFailed) {
        lastSyncAt = DateTime.now();
        _firstSyncRetries = 0; // a clean run resets the fast-retry ladder
      }
    } finally {
      if (token == _runToken) {
        _watchdog?.cancel();
        _watchdog = null;
        _activeRunToken = null;
        if (_watchdogFiredFor(token)) {
          // The run finished after the watchdog had already released the
          // guard: drop the synthetic timeout marker and record the real
          // outcome instead.
          _failures
              .removeWhere((f) => f.entity == 'sync' && f.id == 'timeout');
          lastPushFailed = pushFailed || _failures.isNotEmpty;
          if (!lastPushFailed) lastSyncAt = DateTime.now();
        }
        runStartedAt = null;
      }
      // Recount the rows that are still waiting, whatever happened.
      try {
        pendingCount = await LocalDb.I.pendingSyncCount();
      } catch (_) {}
      if (token == _runToken) {
        syncing = false;
        notifyListeners();
        onSyncDone?.call();
        _scheduleFirstSyncRetry();
      }
    }
  }

  /// (Re)arms the inactivity watchdog for [token]. Called when a run
  /// starts and again after every row/page ([_noteProgress]), so only a
  /// request that makes NO progress for [stuckAfter] is treated as wedged.
  void _armWatchdog(int token) {
    _watchdog?.cancel();
    _watchdogArmedAt = DateTime.now();
    _watchdog = Timer(stuckAfter, () {
      if (!syncing || token != _runToken) return;
      _watchdogFired = true;
      _watchdogFiredToken = token;
      _activeRunToken = null;
      // Release the guard: the sync button must always answer again,
      // even if a Firestore request never completes.
      syncing = false;
      runStartedAt = null;
      lastPushFailed = true;
      _failures.add(SyncFailure(
        entity: 'sync',
        id: 'timeout',
        reason: 'taking too long',
        at: DateTime.now(),
      ));
      notifyListeners();
      // Recover automatically too - the vendor may never tap the pill.
      _scheduleRecoveryRetry();
    });
  }

  /// Heartbeat from the run body: work is still moving, so push the
  /// watchdog deadline out. A healthy multi-minute full re-pull is never
  /// killed; only a genuinely stuck request is.
  void _noteProgress() {
    final token = _activeRunToken;
    if (token == null || token != _runToken || !syncing) return;
    final now = DateTime.now();
    final armedAt = _watchdogArmedAt;
    if (armedAt != null &&
        now.difference(armedAt) < const Duration(seconds: 30)) {
      return; // recent enough - avoid timer churn on every row
    }
    _armWatchdog(token);
  }

  /// True when [token]'s run was already released by the watchdog: its
  /// late `finally` must then remove the synthetic timeout marker and
  /// record the real outcome instead.
  bool _watchdogFiredFor(int token) =>
      _watchdogFired && _watchdogFiredToken == token;

  // Set by the watchdog callback of the CURRENT run (see above).
  bool _watchdogFired = false;
  int _watchdogFiredToken = -1;

  /// Retry shortly after the watchdog released a wedged run. Bounded by
  /// the normal `syncing` guard, so it can never become a busy loop.
  void _scheduleRecoveryRetry() {
    _quickRetry?.cancel();
    _quickRetry = Timer(const Duration(seconds: 15), () {
      if (_vendorId != null && !syncing) run();
    });
  }

  /// First-sync fast retry: after an app UPDATE or a reinstall the local
  /// database is EMPTY and the vendor stares at "Catalog is empty" until
  /// the next 2-minute tick. When the very first sync runs failed (the
  /// network is often not up yet when the app auto-restarts after an OTA
  /// install), retry sooner - 15s, 30s, 45s... bounded at 4 tries, then
  /// the normal 2-minute loop takes over. A dead network can never turn
  /// this into a busy loop.
  void _scheduleFirstSyncRetry() {
    if (lastSyncAt == null &&
        _vendorId != null &&
        (lastPushFailed || _failures.isNotEmpty)) {
      _firstSyncRetries++;
      if (_firstSyncRetries <= 4) {
        _quickRetry?.cancel();
        _quickRetry = Timer(
          Duration(seconds: 15 * _firstSyncRetries),
          () {
            if (_vendorId != null && !syncing) run();
          },
        );
      }
    }
  }

  // ------------------------------------------------------------------
  // Push - catalog entities
  // ------------------------------------------------------------------

  /// Writes one dirty row inside a transaction that refuses to overwrite
  /// a NEWER remote version. In that case the remote copy is adopted
  /// locally instead, so neither device silently loses the other's edit.
  Future<void> _pushEntity<T>({
    required String uid,
    required String collection,
    required String entity,
    required List<T> rows,
    required String Function(T) idOf,
    required int Function(T) updatedAtOf,
    required Map<String, dynamic> Function(T) toRemote,
    required Future<void> Function(T) loadPhoto,
    required Future<bool> Function(String id, int updatedAt) clearDirty,
    required Future<void> Function(String id, Map<String, dynamic> remote) adopt,
  }) async {
    for (final row in rows) {
      _noteProgress();
      final id = idOf(row);
      final localUpdated = updatedAtOf(row);
      try {
        final ref = FirebaseFirestore.instance.doc('vendors/$uid/$collection/$id');
        // Only NOW (one row at a time, for a push) do we load the photo.
        await loadPhoto(row);
        final remoteData = toRemote(row);
        final outcome =
            await FirebaseFirestore.instance.runTransaction((tx) async {
          final remote = await tx.get(ref);
          final remoteDoc = remote.data();
          if (remote.exists && _remoteUpdatedAt(remoteDoc) > localUpdated) {
            return _WriteOutcome(remote: remoteDoc);
          }
          // A push must NEVER erase the cloud photo with a null: when
          // this row has no photo loaded (e.g. a legacy row whose file
          // and base64 were lost) but the cloud already has one, the
          // cloud copy is kept. Photos are only ever REPLACED with a
          // real new photo, never removed by a null overwrite.
          var out = remoteData;
          if (!_hasPhoto(remoteData) && _hasPhoto(remoteDoc)) {
            out = Map<String, dynamic>.from(remoteData)
              ..['photoBase64'] = remoteDoc!['photoBase64'];
          }
          // syncedAt is assigned by the SERVER, never by this phone's
          // clock. That makes the pull cursor reliable even when a doc
          // was created days ago offline and uploaded late.
          tx.set(ref, {
            ...out,
            'syncedAt': FieldValue.serverTimestamp(),
          });
          return const _WriteOutcome();
        });
        if (outcome.remote != null) {
          // Another device won: take its version instead of overwriting.
          await adopt(id, outcome.remote!);
          dataRevision++;
        } else {
          // Edit while the request was in flight? Leave dirty=1 so the
          // newer row is pushed on the next cycle.
          await clearDirty(id, localUpdated);
        }
      } catch (e, s) {
        await _report(entity, id, e, s);
      }
    }
  }

  Future<void> _pushCategories(String uid) async {
    final rows = await LocalDb.I.dirtyCategories();
    await _pushEntity<Category>(
      uid: uid,
      collection: 'categories',
      entity: 'category',
      rows: rows,
      idOf: (c) => c.id,
      updatedAtOf: (c) => c.updatedAt,
      toRemote: (c) => c.toRemoteMap(),
      loadPhoto: (c) async {
        c.photoBase64 = await ImageStore.base64OfRel(c.photoPath) ??
            await LocalDb.I.photoBase64For('categories', c.id);
      },
      clearDirty: (id, ts) => LocalDb.I.clearDirty('categories', id, ts),
      adopt: (id, d) =>
          LocalDb.I.upsertCategoryRemote(_categoryDocToLocal(id, d)),
    );
  }

  Future<void> _pushSubcategories(String uid) async {
    final rows = await LocalDb.I.dirtySubcategories();
    await _pushEntity<Subcategory>(
      uid: uid,
      collection: 'subcategories',
      entity: 'subcategory',
      rows: rows,
      idOf: (s) => s.id,
      updatedAtOf: (s) => s.updatedAt,
      toRemote: (s) => s.toRemoteMap(),
      loadPhoto: (s) async {
        s.photoBase64 = await ImageStore.base64OfRel(s.photoPath) ??
            await LocalDb.I.photoBase64For('subcategories', s.id);
      },
      clearDirty: (id, ts) => LocalDb.I.clearDirty('subcategories', id, ts),
      adopt: (id, d) =>
          LocalDb.I.upsertSubcategoryRemote(_subcategoryDocToLocal(id, d)),
    );
  }

  Future<void> _pushProducts(String uid) async {
    final rows = await LocalDb.I.dirtyProducts();
    await _pushEntity<Product>(
      uid: uid,
      collection: 'products',
      entity: 'product',
      rows: rows,
      idOf: (p) => p.id,
      updatedAtOf: (p) => p.updatedAt,
      toRemote: (p) => p.toRemoteMap(),
      loadPhoto: (p) async {
        p.photoBase64 = await ImageStore.base64OfRel(p.photoPath) ??
            await LocalDb.I.photoBase64For('products', p.id);
      },
      clearDirty: (id, ts) => LocalDb.I.clearDirty('products', id, ts),
      adopt: (id, d) =>
          LocalDb.I.upsertProductRemote(_productDocToLocal(id, d)),
    );
  }

  // ------------------------------------------------------------------
  // Push - orders (chunked line items, order doc LAST)
  // ------------------------------------------------------------------

  Future<void> _pushOrders(String uid) async {
    final rows = await LocalDb.I.dirtyOrders();
    for (final o in rows) {
      _noteProgress();
      try {
        final ref = FirebaseFirestore.instance.doc('vendors/$uid/orders/${o.id}');
        final itemsRef = ref.collection('items');
        final remoteSnap = await ref.get(const GetOptions(source: Source.server));
        final remoteData = remoteSnap.data();
        final remoteUpdated = _remoteUpdatedAt(remoteData);
        final localUpdated = o.updatedAt;

        if (remoteSnap.exists && remoteUpdated > localUpdated) {
          // A newer version lives on another device: adopt it instead of
          // overwriting it with this older local copy.
          await _adoptRemoteOrder(o.id, remoteData!, itemsRef);
          dataRevision++;
          await LocalDb.I.clearOrderDirty(o.id, localUpdated);
          continue;
        }

        final remoteItemsSnap =
            await itemsRef.get(const GetOptions(source: Source.server));
        final ops =
            await _mergeOrderItems(o, itemsRef, remoteItemsSnap.docs);

        // Status is monotonic: once packed or cancelled it never goes
        // back to 'new'. Cancelled wins so a cancel made on one phone is
        // not undone by an older copy from another phone.
        final remoteStatus = remoteData?['status'] as String?;
        final String status;
        if (o.status == 'cancelled' || remoteStatus == 'cancelled') {
          status = 'cancelled';
        } else if (o.status == 'packed' || remoteStatus == 'packed') {
          status = 'packed';
        } else {
          status = o.status;
        }
        final orderData = Map<String, dynamic>.from(o.toRemoteMap())
          ..['status'] = status
          ..['syncedAt'] = FieldValue.serverTimestamp();

        // Items are written in small chunks (and always BEFORE the order
        // doc) so a single request can never approach Firestore's 10 MiB
        // limit, even when every line item carries a base64 photo.
        await _writeItemChunks(
          ref: ref,
          ops: ops,
          localUpdated: localUpdated,
        );

        // Order doc LAST, inside a transaction: if another device wrote a
        // newer version while the chunks were being sent, do not clobber
        // it - adopt its copy instead.
        final won =
            await FirebaseFirestore.instance.runTransaction((tx) async {
          final fresh = await tx.get(ref);
          if (fresh.exists && _remoteUpdatedAt(fresh.data()) > localUpdated) {
            return false;
          }
          tx.set(ref, orderData);
          return true;
        });
        if (won) {
          await LocalDb.I.clearOrderDirty(o.id, localUpdated);
        } else {
          final fresh = await ref.get(const GetOptions(source: Source.server));
          if (fresh.data() != null) {
            await _adoptRemoteOrder(o.id, fresh.data()!, itemsRef);
            dataRevision++;
          }
        }
      } catch (e, s) {
        await _report('order', o.id, e, s);
      }
    }
  }

  /// Identity of a line item EXCLUDING the photo (which is huge and can
  /// differ after a re-compress on another device).
  String _itemKey(Map<String, dynamic> d) => [
        d['productId'] ?? '',
        d['size'] ?? '',
        d['variant'] ?? '',
        d['rate'] ?? '',
        d['qty'] ?? '',
      ].join('|');

  int _opBytes(Map<String, dynamic>? data) {
    if (data == null) return 16;
    try {
      return utf8.encode(jsonEncode(data)).length;
    } catch (_) {
      return 1024;
    }
  }

  String _freeDocId(Set<String> used) {
    var i = 0;
    while (used.contains('$i')) {
      i++;
    }
    used.add('$i');
    return '$i';
  }

  /// Merges local and remote line items by identity:
  /// - local items win on the same identity,
  /// - remote-only items are treated as removals made on THIS device
  ///   (we only get here when the local copy is at least as new),
  /// - remote doc ids are reused so unrelated items keep their history.
  Future<List<_ItemOp>> _mergeOrderItems(
    Order o,
    CollectionReference<Map<String, dynamic>> itemsRef,
    List<QueryDocumentSnapshot<Map<String, dynamic>>> remoteDocs,
  ) async {
    final idByKey = <String, String>{};
    final photoByKey = <String, String>{};
    for (final d in remoteDocs) {
      final data = d.data();
      idByKey.putIfAbsent(_itemKey(data), () => d.id);
      final b = data['photoBase64'];
      if (b is String && b.isNotEmpty) {
        photoByKey.putIfAbsent(_itemKey(data), () => b);
      }
    }
    final used = <String>{};
    final ops = <_ItemOp>[];
    for (final item in o.items) {
      final plain = item.toRemoteMap();
      // Load the item photo FILE only for this push (one item at a time),
      // falling back to the DB base64 column for rows synced from another
      // device. List queries never hold these strings.
      String? b64;
      if (item.dbId != null) {
        b64 = await ImageStore.base64OfRel(item.photoPath) ??
            await LocalDb.I.orderItemPhotoBase64(item.dbId!);
      }
      // This phone lost the item's photo (legacy row): keep the cloud
      // copy instead of overwriting it with a null.
      b64 ??= photoByKey[_itemKey(plain)];
      plain['photoBase64'] = b64;
      final bytes = _opBytes(plain); // size BEFORE adding the sentinel
      final data = Map<String, dynamic>.from(plain)
        ..['syncedAt'] = FieldValue.serverTimestamp();
      final id = idByKey[_itemKey(plain)] ?? _freeDocId(used);
      used.add(id);
      ops.add(_ItemOp(itemsRef.doc(id), data, bytes));
    }
    for (final d in remoteDocs) {
      if (!used.contains(d.id)) {
        ops.add(_ItemOp(d.reference, null, 16));
      }
    }
    return ops;
  }

  /// Commits item writes in small chunks. Each chunk re-checks the order
  /// timestamp inside a transaction so a device that lost the race never
  /// overwrites the winner's line items.
  Future<void> _writeItemChunks({
    required DocumentReference<Map<String, dynamic>> ref,
    required List<_ItemOp> ops,
    required int localUpdated,
  }) async {
    // 2 MiB leaves a wide margin under the 10 MiB request limit; 400 ops
    // leaves room under the 500-write transaction limit.
    const maxBytes = 2 * 1024 * 1024;
    const maxOps = 400;

    Future<void> flush(List<_ItemOp> chunk) async {
      if (chunk.isEmpty) return;
      await FirebaseFirestore.instance.runTransaction((tx) async {
        final fresh = await tx.get(ref);
        if (fresh.exists && _remoteUpdatedAt(fresh.data()) > localUpdated) {
          return; // newer remote version - leave its items untouched
        }
        for (final op in chunk) {
          if (op.data == null) {
            tx.delete(op.ref);
          } else {
            tx.set(op.ref, op.data!);
          }
        }
      });
    }

    var chunk = <_ItemOp>[];
    var bytes = 0;
    for (final op in ops) {
      if (chunk.isNotEmpty &&
          (bytes + op.bytes > maxBytes || chunk.length >= maxOps)) {
        await flush(chunk);
        chunk = <_ItemOp>[];
        bytes = 0;
      }
      chunk.add(op);
      bytes += op.bytes;
    }
    await flush(chunk);
  }

  Future<void> _adoptRemoteOrder(
    String id,
    Map<String, dynamic> remote,
    CollectionReference<Map<String, dynamic>> itemsRef,
  ) async {
    final itemsSnap = await itemsRef.get(const GetOptions(source: Source.server));
    final want = ((remote['itemsCount'] as num?) ?? 0).toInt();
    if (itemsSnap.docs.length < want) return; // incomplete push - ignore it
    final items = itemsSnap.docs
        .map((d) => _orderItemDocToLocal(d.data()))
        .toList();
    await LocalDb.I.upsertOrderRemote(_orderDocToLocal(id, remote), items);
  }

  // ------------------------------------------------------------------
  // Pull
  // ------------------------------------------------------------------

  Future<void> _pull(String uid) async {
    final prefs = await SharedPreferences.getInstance();
    final base = 'vendors/$uid';
    final fs = FirebaseFirestore.instance;

    // One-time migration for installs that used the old CLIENT-clock
    // cursors: read every doc ONCE (including legacy docs that have no
    // syncedAt at all), store the new SERVER-time cursors, flip the flag.
    var fullRepull = !(prefs.getBool(_repullDoneKey) ?? false);
    if (!fullRepull) {
      // SELF-HEAL: the cursor state says a full pull already happened,
      // but the local catalog is EMPTY. That is the state after an app
      // update / DB repair / storage cleanup that lost the cache while
      // SharedPreferences survived - without this check every run would
      // query "everything after the cursor", apply nothing new, and the
      // vendor would stare at an empty catalog forever. One full re-pull
      // repairs it; a genuinely empty vendor is rate-limited so this
      // cannot become a full read on every tick.
      try {
        final now = DateTime.now().millisecondsSinceEpoch;
        final last = prefs.getInt(emptyRepullKey) ?? 0;
        final cooldown = const Duration(hours: 6).inMilliseconds;
        if (now - last > cooldown && await LocalDb.I.isCatalogEmpty()) {
          fullRepull = true;
          await prefs.setInt(emptyRepullKey, now);
        }
      } catch (_) {}
    }
    if (fullRepull) {
      for (final k in [
        'lastPull_categories',
        'lastPull_subcategories',
        'lastPull_products',
        'lastPull_orders',
        ...cursorKeys,
      ]) {
        await prefs.remove(k);
      }
    }

    var ok = true;
    void add(bool v) => ok = v && ok;

    add(await _pullCollection(
      'category',
      fs.collection('$base/categories'),
      _catCursorKey,
      (id, d) => LocalDb.I.upsertCategoryRemote(_categoryDocToLocal(id, d)),
      prefs,
      fullRepull,
    ));
    add(await _pullCollection(
      'subcategory',
      fs.collection('$base/subcategories'),
      _subCursorKey,
      (id, d) =>
          LocalDb.I.upsertSubcategoryRemote(_subcategoryDocToLocal(id, d)),
      prefs,
      fullRepull,
    ));
    add(await _pullCollection(
      'product',
      fs.collection('$base/products'),
      _prodCursorKey,
      (id, d) => LocalDb.I.upsertProductRemote(_productDocToLocal(id, d)),
      prefs,
      fullRepull,
    ));
    add(await _pullOrders(fs.collection('$base/orders'), prefs, fullRepull));

    // Legacy fallback: OLD app versions still write docs without a
    // `syncedAt` field - invisible to the cursor queries above. After the
    // one-time full re-pull is done, keep reading them by `updatedAt`.
    if (!fullRepull) {
      add(await _pullCollection(
        'category',
        fs.collection('$base/categories'),
        _catLegacyCursorKey,
        (id, d) => LocalDb.I.upsertCategoryRemote(_categoryDocToLocal(id, d)),
        prefs,
        false,
        legacy: true,
      ));
      add(await _pullCollection(
        'subcategory',
        fs.collection('$base/subcategories'),
        _subLegacyCursorKey,
        (id, d) =>
            LocalDb.I.upsertSubcategoryRemote(_subcategoryDocToLocal(id, d)),
        prefs,
        false,
        legacy: true,
      ));
      add(await _pullCollection(
        'product',
        fs.collection('$base/products'),
        _prodLegacyCursorKey,
        (id, d) => LocalDb.I.upsertProductRemote(_productDocToLocal(id, d)),
        prefs,
        false,
        legacy: true,
      ));
      add(await _pullOrders(fs.collection('$base/orders'), prefs, false,
          legacy: true));
    }

    // Only finish the migration if EVERY collection was read cleanly.
    // Otherwise the next run repeats the full re-pull instead of moving
    // to a cursor that might skip a failed/incomplete order.
    if (fullRepull && ok) {
      await prefs.setBool(_repullDoneKey, true);
    }
  }

  /// Orders (with their item snapshots incl. photos). Orders older than
  /// 1 month are not pulled anymore - history is retained for a month.
  ///
  /// One incomplete or failing order must never block the rest: it is
  /// SKIPPED (recorded in the retry queue, the cursor moves past it) and
  /// the orders behind it still pull. The skipped order is retried from
  /// the queue on the next pull, even though the cursor has moved on.
  Future<bool> _pullOrders(
    CollectionReference<Map<String, dynamic>> col,
    SharedPreferences prefs,
    bool fullRepull, {
    bool legacy = false,
  }) async {
    try {
      if (!fullRepull && !legacy) {
        // Clear old debt first: the orders skipped by earlier pulls.
        await _retrySkippedOrders(col, prefs);
      }
      return await _pullOrdersPass(col, prefs, fullRepull, legacy);
    } catch (e, s) {
      await _reportStage('pull orders', e, s);
      return false;
    }
  }

  /// Applies one pulled order doc (fetches its item subcollection and
  /// upserts it locally). Returns [_OrderApplyResult.incomplete] when the
  /// remote push is still mid-flight (fewer item docs than `itemsCount`)
  /// so the caller can skip and retry it later. Throws on real failures.
  Future<_OrderApplyResult> _applyPulledOrder(
      DocumentSnapshot<Map<String, dynamic>> d) async {
    // Query results always carry data; the retry path guards the
    // no-data case before calling.
    final data = d.data()!;
    final itemsSnap = await d.reference
        .collection('items')
        .get(const GetOptions(source: Source.server));
    final want = ((data['itemsCount'] as num?) ?? 0).toInt();
    if (itemsSnap.docs.length < want) return _OrderApplyResult.incomplete;
    final items =
        itemsSnap.docs.map((it) => _orderItemDocToLocal(it.data())).toList();
    final changed = await LocalDb.I.upsertOrderRemote(
        _orderDocToLocal(d.id, data), items);
    if (changed) dataRevision++;
    return _OrderApplyResult.applied;
  }

  /// Retries the orders skipped by earlier pulls (cursor already past
  /// them) by fetching each document by id. A read error (offline) keeps
  /// the id queued without burning an attempt.
  Future<void> _retrySkippedOrders(
    CollectionReference<Map<String, dynamic>> col,
    SharedPreferences prefs,
  ) async {
    final queue = OrderRetryQueue.decode(prefs.getString(OrderRetryQueue.storeKey));
    if (queue.isEmpty) return;
    var changed = false;
    for (final id in queue.ids.toList()) {
      _noteProgress();
      try {
        final snap =
            await col.doc(id).get(const GetOptions(source: Source.server));
        final result = !snap.exists || snap.data() == null
            ? _OrderApplyResult.applied // gone remotely - stop retrying
            : await _applyPulledOrder(snap);
        if (result == _OrderApplyResult.applied) {
          changed = queue.recordSuccess(id) || changed;
        } else {
          changed = queue.recordSkip(id) || changed;
        }
      } catch (e, s) {
        await _report('order', id, e, s);
        // keep it queued for the next pull
      }
    }
    if (changed) {
      await prefs.setString(OrderRetryQueue.storeKey, queue.encode());
    }
  }

  Future<bool> _pullOrdersPass(
    CollectionReference<Map<String, dynamic>> col,
    SharedPreferences prefs,
    bool fullRepull,
    bool legacy,
  ) async {
    final cursorKey = legacy ? _orderLegacyCursorKey : _orderCursorKey;
    final start = fullRepull ? null : _readPullCursor(prefs, cursorKey);
    final queue = OrderRetryQueue.decode(prefs.getString(OrderRetryQueue.storeKey));
    var queueChanged = false;
    PullCursor? lastApplied;
    final historyCutoff =
        DateTime.now().millisecondsSinceEpoch - 31 * 24 * 3600 * 1000;

    while (true) {
      final snap = await _pullPageQuery(
        col,
        fullRepull,
        lastApplied ?? start,
        _orderPageSize,
        legacy: legacy,
      ).get(const GetOptions(source: Source.server));
      if (snap.docs.isEmpty) break;
      _noteProgress();
      for (final d in snap.docs) {
        _noteProgress();
        final data = d.data();
        final created = ((data['createdAt'] as num?) ?? 0).toInt();
        final cursor = PullCursor(_docCursorUs(legacy, data), d.id);
        if (created < historyCutoff) {
          lastApplied = cursor; // intentionally expired from history
          if (queue.recordSuccess(d.id)) queueChanged = true;
          continue;
        }
        try {
          if (await _applyPulledOrder(d) == _OrderApplyResult.applied) {
            if (queue.recordSuccess(d.id)) queueChanged = true;
          } else {
            // Item chunks are still being written (or a crash cut them
            // short). Skip this order NOW so the ones behind it still
            // pull, and retry it from the queue on the next pull.
            if (queue.recordSkip(d.id)) queueChanged = true;
          }
        } catch (e, s) {
          await _report('order', d.id, e, s);
          // Skip the failing order, keep pulling the rest; it is
          // retried from the queue on the next pull.
          if (queue.recordSkip(d.id)) queueChanged = true;
        }
        // The cursor ALWAYS advances past this document - a bad order
        // no longer wedges the whole pull behind itself.
        lastApplied = cursor;
      }
      if (snap.docs.length < _orderPageSize) break;
    }

    if (lastApplied != null &&
        (start == null || _cursorAfter(lastApplied, start))) {
      await _writePullCursor(prefs, cursorKey, lastApplied);
    }
    if (queueChanged) {
      await prefs.setString(OrderRetryQueue.storeKey, queue.encode());
    }
    return true;
  }

  Future<bool> _pullCollection(
    String entity,
    Query<Map<String, dynamic>> col,
    String prefKey,
    Future<void> Function(String id, Map<String, dynamic> data) apply,
    SharedPreferences prefs,
    bool fullRepull, {
    bool legacy = false,
  }) async {
    try {
      final start = fullRepull ? null : _readPullCursor(prefs, prefKey);
      PullCursor? lastApplied;
      var hadFailure = false;

      while (true) {
        final snap = await _pullPageQuery(
          col, fullRepull, lastApplied ?? start, _pullPageSize,
          legacy: legacy,
        ).get(const GetOptions(source: Source.server));
        if (snap.docs.isEmpty) break;
        _noteProgress();
        for (final d in snap.docs) {
          _noteProgress();
          final data = d.data();
          try {
            await apply(d.id, data);
            dataRevision++; // HomeShell reloads only when this changes
            lastApplied = PullCursor(_docCursorUs(legacy, data), d.id);
          } catch (e, s) {
            hadFailure = true;
            await _report(entity, d.id, e, s);
            break; // keep the cursor BEHIND the failing doc
          }
        }
        if (hadFailure || snap.docs.length < _pullPageSize) break;
      }

      if (!hadFailure &&
          lastApplied != null &&
          (start == null || _cursorAfter(lastApplied, start))) {
        await _writePullCursor(prefs, prefKey, lastApplied);
      }
      return !hadFailure;
    } catch (e, s) {
      await _reportStage('pull $entity', e, s);
      return false;
    }
  }

  // ------------------------------------------------------------------
  // Firestore doc -> local row converters
  // ------------------------------------------------------------------

  Map<String, dynamic> _categoryDocToLocal(String id, Map<String, dynamic> d) => {
        'id': id,
        'name': (d['name'] ?? '') as String,
        'photo_path': null,
        'photo_base64': d['photoBase64'] as String?,
        'sort_index': ((d['sortIndex'] as num?) ?? 0).toInt(),
        'deleted': d['deleted'] == true ? 1 : 0,
        'updated_at': ((d['updatedAt'] as num?) ?? 0).toInt(),
      };

  Map<String, dynamic> _subcategoryDocToLocal(String id, Map<String, dynamic> d) => {
        'id': id,
        'category_id': (d['categoryId'] ?? '') as String,
        'name': (d['name'] ?? '') as String,
        'photo_path': null,
        'photo_base64': d['photoBase64'] as String?,
        'sort_index': ((d['sortIndex'] as num?) ?? 0).toInt(),
        'deleted': d['deleted'] == true ? 1 : 0,
        'updated_at': ((d['updatedAt'] as num?) ?? 0).toInt(),
      };

  Map<String, dynamic> _productDocToLocal(String id, Map<String, dynamic> d) => {
        'id': id,
        'subcategory_id': (d['subcategoryId'] ?? '') as String,
        'name': (d['name'] ?? '') as String,
        'rate': ((d['rate'] as num?) ?? 0).toDouble(),
        'sizes': jsonEncode(_stringList(d['sizes'])),
        'variants': jsonEncode(_stringList(d['variants'])),
        'variant_qty': jsonEncode(_intMapFromRemote(d['variantQty'])),
        'stockout_variants': jsonEncode(_stringList(d['stockOutVariants'])),
        'photo_path': null,
        'photo_base64': d['photoBase64'] as String?,
        'stock_out': d['stockOut'] == true ? 1 : 0,
        'deleted': d['deleted'] == true ? 1 : 0,
        'updated_at': ((d['updatedAt'] as num?) ?? 0).toInt(),
      };

  Map<String, dynamic> _orderDocToLocal(String id, Map<String, dynamic> d) => {
        'id': id,
        'customer_name': (d['customerName'] ?? '') as String,
        'shop_name': (d['shopName'] ?? '') as String,
        'city': (d['city'] ?? '') as String,
        'address': (d['address'] ?? '') as String,
        'mobile': (d['mobile'] ?? '') as String,
        'note': (d['note'] ?? '') as String,
        'status': (d['status'] ?? 'new') as String,
        'total': ((d['total'] as num?) ?? 0).toDouble(),
        'items_count': ((d['itemsCount'] as num?) ?? 0).toInt(),
        'created_at': ((d['createdAt'] as num?) ?? 0).toInt(),
        'updated_at': ((d['updatedAt'] as num?) ?? 0).toInt(),
      };

  Map<String, dynamic> _orderItemDocToLocal(Map<String, dynamic> d) => {
        'product_id': (d['productId'] ?? '') as String,
        'name': (d['name'] ?? '') as String,
        'rate': ((d['rate'] as num?) ?? 0).toDouble(),
        'size': (d['size'] ?? '') as String,
        'variant': (d['variant'] ?? '') as String,
        'qty': ((d['qty'] as num?) ?? 1).toInt(),
        'photo_base64': d['photoBase64'] as String?,
      };

  List<String> _stringList(dynamic v) {
    if (v is List) return v.map((e) => e.toString()).toList();
    return const [];
  }

  Map<String, int> _intMapFromRemote(dynamic v) {
    if (v is Map) {
      return v.map((k, val) {
        final q = val is num ? val.toInt() : 1;
        return MapEntry(k.toString(), q < 1 ? 1 : q);
      });
    }
    return const {};
  }
}
