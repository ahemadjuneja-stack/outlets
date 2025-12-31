import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart' hide Category;
import 'package:shared_preferences/shared_preferences.dart';

import 'local_db.dart';

/// Offline-first sync engine.
///
/// - All writes go to SQLite immediately (marked dirty).
/// - `schedule()` pushes dirty rows to Firestore ~3s after a change.
/// - A background loop pushes/pulls every 2 minutes and on app start.
/// - Deletes sync as `deleted: true` docs; other devices keep a local
///   tombstone so Recently Deleted can restore accidental deletes.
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

  void schedule() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(seconds: 3), () => run());
  }

  Future<void> run() async {
    final uid = _vendorId;
    if (uid == null || syncing) return;
    syncing = true;
    notifyListeners();
    var pushFailed = false;
    try {
      // Each stage is isolated: one failing collection must not stop
      // the others from being pushed or pulled.
      try {
        await _pushCategories(uid);
      } catch (_) {
        pushFailed = true;
      }
      try {
        await _pushSubcategories(uid);
      } catch (_) {
        pushFailed = true;
      }
      try {
        await _pushProducts(uid);
      } catch (_) {
        pushFailed = true;
      }
      try {
        await _pushOrders(uid);
      } catch (_) {
        pushFailed = true;
      }
      try {
        await _pull(uid);
      } catch (_) {
        // Offline / Firebase unreachable: keep calm, retry on next cycle.
      }
      if (!pushFailed) lastSyncAt = DateTime.now();
      lastPushFailed = pushFailed;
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
  // Push
  // ------------------------------------------------------------------

  Future<void> _pushCategories(String uid) async {
    final rows = await LocalDb.I.dirtyCategories();
    for (final c in rows) {
      await FirebaseFirestore.instance
          .doc('vendors/$uid/categories/${c.id}')
          .set(c.toRemoteMap());
      await LocalDb.I.clearDirty('categories', c.id);
    }
  }

  Future<void> _pushSubcategories(String uid) async {
    final rows = await LocalDb.I.dirtySubcategories();
    for (final s in rows) {
      await FirebaseFirestore.instance
          .doc('vendors/$uid/subcategories/${s.id}')
          .set(s.toRemoteMap());
      await LocalDb.I.clearDirty('subcategories', s.id);
    }
  }

  Future<void> _pushProducts(String uid) async {
    final rows = await LocalDb.I.dirtyProducts();
    for (final pr in rows) {
      await FirebaseFirestore.instance
          .doc('vendors/$uid/products/${pr.id}')
          .set(pr.toRemoteMap());
      await LocalDb.I.clearDirty('products', pr.id);
    }
  }

  Future<void> _pushOrders(String uid) async {
    final rows = await LocalDb.I.dirtyOrders();
    for (final o in rows) {
      final ref = FirebaseFirestore.instance.doc('vendors/$uid/orders/${o.id}');
      final batch = FirebaseFirestore.instance.batch();
      batch.set(ref, o.toRemoteMap());
      for (var i = 0; i < o.items.length; i++) {
        batch.set(ref.collection('items').doc('$i'), o.items[i].toRemoteMap());
      }
      // Delete item docs left over from an earlier push (items removed
      // from the order meanwhile), so every device sees the exact same
      // history - no ghost items ever come back.
      try {
        final existing = await ref.collection('items').get();
        for (final d in existing.docs) {
          final idx = int.tryParse(d.id);
          if (idx != null && idx >= o.items.length) batch.delete(d.reference);
        }
      } catch (_) {}
      await batch.commit();
      await LocalDb.I.clearOrderDirty(o.id);
    }
  }

  // ------------------------------------------------------------------
  // Pull
  // ------------------------------------------------------------------

  Future<void> _pull(String uid) async {
    final prefs = await SharedPreferences.getInstance();
    final base = 'vendors/$uid';
    final fs = FirebaseFirestore.instance;

    await _pullCollection(
      fs.collection('$base/categories'),
      'lastPull_categories',
      (id, d) => LocalDb.I.upsertCategoryRemote(_categoryDocToLocal(id, d)),
      prefs,
    );
    await _pullCollection(
      fs.collection('$base/subcategories'),
      'lastPull_subcategories',
      (id, d) => LocalDb.I.upsertSubcategoryRemote(_subcategoryDocToLocal(id, d)),
      prefs,
    );
    await _pullCollection(
      fs.collection('$base/products'),
      'lastPull_products',
      (id, d) => LocalDb.I.upsertProductRemote(_productDocToLocal(id, d)),
      prefs,
    );

    // Orders (with their item snapshots incl. photos). Orders older than
    // 1 month are not pulled anymore - history is retained for a month.
    try {
      final last = prefs.getInt('lastPull_orders') ?? 0;
      final historyCutoff = DateTime.now().millisecondsSinceEpoch - 31 * 24 * 3600 * 1000;
      final snap = await fs
          .collection('$base/orders')
          .where('updatedAt', isGreaterThan: last)
          .get(const GetOptions(source: Source.server));
      var maxUpd = last;
      for (final d in snap.docs) {
        final data = d.data();
        final upd = ((data['updatedAt'] as num?) ?? 0).toInt();
        if (upd > maxUpd) maxUpd = upd;
        final created = ((data['createdAt'] as num?) ?? 0).toInt();
        if (created < historyCutoff) continue; // older than 1 month
        // One broken order must not block the rest of the history.
        try {
          final itemsSnap = await d.reference.collection('items').get();
          final items = itemsSnap.docs.map((it) => _orderItemDocToLocal(it.data())).toList();
          await LocalDb.I.upsertOrderRemote(_orderDocToLocal(d.id, data), items);
        } catch (_) {}
      }
      if (maxUpd > last) await prefs.setInt('lastPull_orders', maxUpd);
    } catch (_) {}
  }

  Future<void> _pullCollection(
    Query<Map<String, dynamic>> col,
    String prefKey,
    Future<void> Function(String id, Map<String, dynamic> data) apply,
    SharedPreferences prefs,
  ) async {
    try {
      final last = prefs.getInt(prefKey) ?? 0;
      final snap = await col
          .where('updatedAt', isGreaterThan: last)
          .get(const GetOptions(source: Source.server));
      var maxUpd = last;
      for (final d in snap.docs) {
        final data = d.data();
        final upd = ((data['updatedAt'] as num?) ?? 0).toInt();
        if (upd > maxUpd) maxUpd = upd;
        await apply(d.id, data);
      }
      if (maxUpd > last) await prefs.setInt(prefKey, maxUpd);
    } catch (_) {
      // Offline: keep working locally.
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
