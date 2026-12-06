import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart' hide Order;
import 'package:flutter/foundation.dart' hide Category;
import 'package:shared_preferences/shared_preferences.dart';

import '../models.dart';
import 'crash_reporter.dart';
import 'image_store.dart';
import 'local_db.dart';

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

/// (server time, document id) - the id breaks ties when several docs
/// were written in the same microsecond, so pagination skips nothing.
class _PullCursor {
  final int us;
  final String id;
  const _PullCursor(this.us, this.id);
}

/// One pending item-document write (data == null means delete).
class _ItemOp {
  final DocumentReference<Map<String, dynamic>> ref;
  final Map<String, dynamic>? data;
  final int bytes;
  const _ItemOp(this.ref, this.data, this.bytes);
}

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

  bool syncing = false;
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
  static const _catCursorKey = 'lastSync_categories';
  static const _subCursorKey = 'lastSync_subcategories';
  static const _prodCursorKey = 'lastSync_products';
  static const _orderCursorKey = 'lastSync_orders';

  /// All cursor / migration keys, so a vendor switch can reset them.
  static const cursorKeys = [
    _repullDoneKey,
    _catCursorKey,
    _subCursorKey,
    _prodCursorKey,
    _orderCursorKey,
  ];

  String? get vendorId => _vendorId;

  void attach(String uid) {
    if (_vendorId == uid && _loop != null) return;
    _vendorId = uid;
    _loop?.cancel();
    _loop = Timer.periodic(const Duration(seconds: 120), (_) => run());
    run();
  }

  void detach() {
    _vendorId = null;
    _loop?.cancel();
    _loop = null;
    _debounce?.cancel();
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
  Future<void> shutdown() async {
    _vendorId = null;
    _loop?.cancel();
    _loop = null;
    _debounce?.cancel();
    while (syncing) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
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

  bool _cursorAfter(_PullCursor a, _PullCursor b) =>
      a.us > b.us || (a.us == b.us && a.id.compareTo(b.id) > 0);

  _PullCursor? _readPullCursor(SharedPreferences prefs, String key) {
    final v = prefs.get(key);
    if (v is String) {
      try {
        final m = jsonDecode(v) as Map<String, dynamic>;
        return _PullCursor(m['us'] as int, m['id'] as String);
      } catch (_) {
        return null;
      }
    }
    if (v is int) return _PullCursor(v * 1000, ''); // old ms cursor
    return null;
  }

  Future<void> _writePullCursor(
          SharedPreferences prefs, String key, _PullCursor c) =>
      prefs.setString(
          key, jsonEncode(<String, dynamic>{'us': c.us, 'id': c.id}));

  Query<Map<String, dynamic>> _pullPageQuery(
    Query<Map<String, dynamic>> col,
    bool fullRepull,
    _PullCursor? cursor,
    int pageSize,
  ) {
    // Full re-pull must NOT filter/order by syncedAt: legacy documents
    // without that field would be invisible. Order by document id only.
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

  Future<void> run() async {
    final uid = _vendorId;
    if (uid == null || syncing) return;
    syncing = true;
    _failures.clear();
    notifyListeners();
    var pushFailed = false;
    try {
      // Each stage is isolated: one failing collection must not stop
      // the others from being pushed or pulled.
      try {
        await _pushCategories(uid);
      } catch (e, s) {
        pushFailed = true;
        await _reportStage('categories', e, s);
      }
      try {
        await _pushSubcategories(uid);
      } catch (e, s) {
        pushFailed = true;
        await _reportStage('subcategories', e, s);
      }
      try {
        await _pushProducts(uid);
      } catch (e, s) {
        pushFailed = true;
        await _reportStage('products', e, s);
      }
      try {
        await _pushOrders(uid);
      } catch (e, s) {
        pushFailed = true;
        await _reportStage('orders', e, s);
      }
      try {
        await _pull(uid);
      } catch (e, s) {
        // Offline / Firebase unreachable: keep calm, retry on next cycle.
        await _reportStage('pull', e, s);
      }
      lastPushFailed = pushFailed || _failures.isNotEmpty;
      if (!lastPushFailed) lastSyncAt = DateTime.now();
    } finally {
      // Recount the rows that are still waiting, whatever happened.
      try {
        pendingCount = await LocalDb.I.pendingSyncCount();
      } catch (_) {}
      syncing = false;
      notifyListeners();
      onSyncDone?.call();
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
    final fullRepull = !(prefs.getBool(_repullDoneKey) ?? false);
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

    final results = <bool>[
      await _pullCollection(
        'category',
        fs.collection('$base/categories'),
        _catCursorKey,
        (id, d) => LocalDb.I.upsertCategoryRemote(_categoryDocToLocal(id, d)),
        prefs,
        fullRepull,
      ),
      await _pullCollection(
        'subcategory',
        fs.collection('$base/subcategories'),
        _subCursorKey,
        (id, d) =>
            LocalDb.I.upsertSubcategoryRemote(_subcategoryDocToLocal(id, d)),
        prefs,
        fullRepull,
      ),
      await _pullCollection(
        'product',
        fs.collection('$base/products'),
        _prodCursorKey,
        (id, d) => LocalDb.I.upsertProductRemote(_productDocToLocal(id, d)),
        prefs,
        fullRepull,
      ),
      await _pullOrders(fs.collection('$base/orders'), prefs, fullRepull),
    ];

    // Only finish the migration if EVERY collection was read cleanly.
    // Otherwise the next run repeats the full re-pull instead of moving
    // to a cursor that might skip a failed/incomplete order.
    if (fullRepull && results.every((ok) => ok)) {
      await prefs.setBool(_repullDoneKey, true);
    }
  }

  /// Orders (with their item snapshots incl. photos). Orders older than
  /// 1 month are not pulled anymore - history is retained for a month.
  Future<bool> _pullOrders(
    CollectionReference<Map<String, dynamic>> col,
    SharedPreferences prefs,
    bool fullRepull,
  ) async {
    try {
      final start = fullRepull ? null : _readPullCursor(prefs, _orderCursorKey);
      _PullCursor? lastApplied;
      var hadFailure = false;
      var incomplete = false;
      final historyCutoff =
          DateTime.now().millisecondsSinceEpoch - 31 * 24 * 3600 * 1000;

      while (true) {
        final snap = await _pullPageQuery(
          col, fullRepull, lastApplied ?? start, _orderPageSize,
        ).get(const GetOptions(source: Source.server));
        if (snap.docs.isEmpty) break;
        for (final d in snap.docs) {
          final data = d.data();
          final created = ((data['createdAt'] as num?) ?? 0).toInt();
          final cursor = _PullCursor(_syncedAtUs(data), d.id);
          if (created < historyCutoff) {
            lastApplied = cursor; // intentionally expired from history
            continue;
          }
          try {
            final itemsSnap = await d.reference
                .collection('items')
                .get(const GetOptions(source: Source.server));
            final want = ((data['itemsCount'] as num?) ?? 0).toInt();
            if (itemsSnap.docs.length < want) {
              // Item chunks are still being written (or a crash cut them
              // short). Keep the cursor BEHIND this order and retry it
              // on the next pull instead of skipping it forever.
              incomplete = true;
              break;
            }
            final items = itemsSnap.docs
                .map((it) => _orderItemDocToLocal(it.data()))
                .toList();
            final changed = await LocalDb.I.upsertOrderRemote(
                _orderDocToLocal(d.id, data), items);
            if (changed) dataRevision++;
            lastApplied = cursor;
          } catch (e, s) {
            hadFailure = true;
            await _report('order', d.id, e, s);
            break; // keep the cursor BEHIND the failing doc
          }
        }
        if (hadFailure || incomplete || snap.docs.length < _orderPageSize) {
          break;
        }
      }

      if (!hadFailure &&
          !incomplete &&
          lastApplied != null &&
          (start == null || _cursorAfter(lastApplied, start))) {
        await _writePullCursor(prefs, _orderCursorKey, lastApplied);
      }
      return !hadFailure && !incomplete;
    } catch (e, s) {
      await _reportStage('pull orders', e, s);
      return false;
    }
  }

  Future<bool> _pullCollection(
    String entity,
    Query<Map<String, dynamic>> col,
    String prefKey,
    Future<void> Function(String id, Map<String, dynamic> data) apply,
    SharedPreferences prefs,
    bool fullRepull,
  ) async {
    try {
      final start = fullRepull ? null : _readPullCursor(prefs, prefKey);
      _PullCursor? lastApplied;
      var hadFailure = false;

      while (true) {
        final snap = await _pullPageQuery(
          col, fullRepull, lastApplied ?? start, _pullPageSize,
        ).get(const GetOptions(source: Source.server));
        if (snap.docs.isEmpty) break;
        for (final d in snap.docs) {
          final data = d.data();
          try {
            await apply(d.id, data);
            dataRevision++; // HomeShell reloads only when this changes
            lastApplied = _PullCursor(_syncedAtUs(data), d.id);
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
