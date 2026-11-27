import 'dart:convert';
import 'dart:io';

import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart' as p;

import '../models.dart';
import 'image_store.dart';

/// Local-first database. Every daily action (browsing, cart, orders,
/// inventory edits) reads and writes here instantly - no network needed.
class LocalDb {
  LocalDb._();
  static final LocalDb I = LocalDb._();

  Database? _db;

  Future<Database> get database async {
    _db ??= await _open();
    return _db!;
  }

  Future<Database> _open() async {
    await ImageStore.init();
    final path = p.join(await getDatabasesPath(), 'outlet_v1.db');
    return openDatabase(
      path,
      version: 2,
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          // v2: per-variant default quantity, per-variant out-of-stock
          // labels and the order customer note.
          await db.execute("ALTER TABLE products ADD COLUMN variant_qty TEXT DEFAULT '{}'");
          await db.execute("ALTER TABLE products ADD COLUMN stockout_variants TEXT DEFAULT '[]'");
          await db.execute("ALTER TABLE orders ADD COLUMN note TEXT DEFAULT ''");
        }
      },
      onCreate: (db, v) async {
        await db.execute('''
          CREATE TABLE categories (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            photo_path TEXT,
            photo_base64 TEXT,
            sort_index INTEGER DEFAULT 0,
            deleted INTEGER DEFAULT 0,
            dirty INTEGER DEFAULT 0,
            updated_at INTEGER NOT NULL
          )
        ''');
        await db.execute('''
          CREATE TABLE subcategories (
            id TEXT PRIMARY KEY,
            category_id TEXT NOT NULL,
            name TEXT NOT NULL,
            photo_path TEXT,
            photo_base64 TEXT,
            sort_index INTEGER DEFAULT 0,
            deleted INTEGER DEFAULT 0,
            dirty INTEGER DEFAULT 0,
            updated_at INTEGER NOT NULL
          )
        ''');
        await db.execute('''
          CREATE TABLE products (
            id TEXT PRIMARY KEY,
            subcategory_id TEXT NOT NULL,
            name TEXT NOT NULL,
            rate REAL NOT NULL DEFAULT 0,
            sizes TEXT DEFAULT '[]',
            variants TEXT DEFAULT '[]',
            variant_qty TEXT DEFAULT '{}',
            stockout_variants TEXT DEFAULT '[]',
            photo_path TEXT,
            photo_base64 TEXT,
            stock_out INTEGER DEFAULT 0,
            deleted INTEGER DEFAULT 0,
            dirty INTEGER DEFAULT 0,
            updated_at INTEGER NOT NULL
          )
        ''');
        await db.execute('''
          CREATE TABLE cart_items (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            product_id TEXT NOT NULL,
            name TEXT NOT NULL,
            rate REAL NOT NULL,
            size TEXT DEFAULT '',
            variant TEXT DEFAULT '',
            qty INTEGER NOT NULL DEFAULT 1,
            photo_base64 TEXT
          )
        ''');
        await db.execute('''
          CREATE TABLE orders (
            id TEXT PRIMARY KEY,
            customer_name TEXT NOT NULL,
            shop_name TEXT DEFAULT '',
            city TEXT DEFAULT '',
            address TEXT DEFAULT '',
            mobile TEXT DEFAULT '',
            note TEXT DEFAULT '',
            status TEXT DEFAULT 'new',
            total REAL DEFAULT 0,
            items_count INTEGER DEFAULT 0,
            created_at INTEGER NOT NULL,
            updated_at INTEGER NOT NULL,
            dirty INTEGER DEFAULT 1
          )
        ''');
        await db.execute('''
          CREATE TABLE order_items (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            order_id TEXT NOT NULL,
            product_id TEXT DEFAULT '',
            name TEXT NOT NULL,
            rate REAL NOT NULL,
            size TEXT DEFAULT '',
            variant TEXT DEFAULT '',
            qty INTEGER NOT NULL DEFAULT 1,
            photo_base64 TEXT
          )
        ''');
        await db.execute('''
          CREATE TABLE tombstones (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            entity_type TEXT NOT NULL,
            entity_id TEXT NOT NULL,
            name TEXT DEFAULT '',
            snapshot TEXT NOT NULL,
            deleted_at INTEGER NOT NULL
          )
        ''');
      },
    );
  }

  // ------------------------------------------------------------------
  // Reads
  // ------------------------------------------------------------------

  Future<List<Category>> activeCategories() async {
    final db = await database;
    final rows = await db.query(
      'categories',
      where: 'deleted = 0',
      orderBy: 'sort_index ASC, name COLLATE NOCASE ASC',
    );
    return rows.map(Category.fromMap).toList();
  }

  Future<List<Subcategory>> activeSubcategories() async {
    final db = await database;
    final rows = await db.query(
      'subcategories',
      where: 'deleted = 0',
      orderBy: 'sort_index ASC, name COLLATE NOCASE ASC',
    );
    return rows.map(Subcategory.fromMap).toList();
  }

  Future<List<Product>> activeProducts() async {
    final db = await database;
    final rows = await db.query(
      'products',
      where: 'deleted = 0',
      orderBy: 'updated_at DESC',
    );
    return rows.map(Product.fromMap).toList();
  }

  Future<List<Category>> dirtyCategories() async {
    final db = await database;
    final rows = await db.query('categories', where: 'dirty = 1', limit: 300);
    return rows.map(Category.fromMap).toList();
  }

  Future<List<Subcategory>> dirtySubcategories() async {
    final db = await database;
    final rows = await db.query('subcategories', where: 'dirty = 1', limit: 300);
    return rows.map(Subcategory.fromMap).toList();
  }

  Future<List<Product>> dirtyProducts() async {
    final db = await database;
    final rows = await db.query('products', where: 'dirty = 1', limit: 300);
    return rows.map(Product.fromMap).toList();
  }

  // ------------------------------------------------------------------
  // Local writes
  // ------------------------------------------------------------------

  Future<void> upsertCategory(Category c) async {
    final db = await database;
    await db.insert('categories', c.toMap(), conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> upsertSubcategory(Subcategory s) async {
    final db = await database;
    await db.insert('subcategories', s.toMap(), conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> upsertProduct(Product pr) async {
    final db = await database;
    await db.insert('products', pr.toMap(), conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> clearDirty(String table, String id) async {
    final db = await database;
    await db.update(table, {'dirty': 0}, where: 'id = ?', whereArgs: [id]);
  }

  // ------------------------------------------------------------------
  // Cart
  // ------------------------------------------------------------------

  Future<List<CartItem>> cartItems() async {
    final db = await database;
    final rows = await db.query('cart_items', orderBy: 'id ASC');
    return rows.map(CartItem.fromMap).toList();
  }

  Future<CartItem?> findCartMerge(String productId, String size, String variant) async {
    final db = await database;
    final rows = await db.query(
      'cart_items',
      where: 'product_id = ? AND size = ? AND variant = ?',
      whereArgs: [productId, size, variant],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return CartItem.fromMap(rows.first);
  }

  Future<void> insertCartItem(CartItem c) async {
    final db = await database;
    await db.insert('cart_items', c.toMap());
  }

  Future<void> updateCartQty(int id, int qty) async {
    final db = await database;
    if (qty < 1) {
      await db.delete('cart_items', where: 'id = ?', whereArgs: [id]);
    } else {
      await db.update('cart_items', {'qty': qty}, where: 'id = ?', whereArgs: [id]);
    }
  }

  Future<void> deleteCartItem(int id) async {
    final db = await database;
    await db.delete('cart_items', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> clearCart() async {
    final db = await database;
    await db.delete('cart_items');
  }

  // ------------------------------------------------------------------
  // Orders
  // ------------------------------------------------------------------

  Future<List<Order>> allOrders() async {
    final db = await database;
    final rows = await db.query('orders', orderBy: 'created_at DESC');
    return rows.map(Order.fromMap).toList();
  }

  Future<List<OrderItem>> orderItems(String orderId) async {
    final db = await database;
    final rows = await db.query('order_items', where: 'order_id = ?', whereArgs: [orderId]);
    return rows.map(OrderItem.fromMap).toList();
  }

  Future<List<Order>> dirtyOrders() async {
    final db = await database;
    final rows = await db.query('orders', where: 'dirty = 1', limit: 100);
    final out = <Order>[];
    for (final r in rows) {
      final items = await orderItems(r['id'] as String);
      out.add(Order.fromMap(r, items: items));
    }
    return out;
  }

  Future<void> insertOrder(Order o) async {
    final db = await database;
    await db.insert('orders', o.toMap(), conflictAlgorithm: ConflictAlgorithm.replace);
    for (final it in o.items) {
      await db.insert('order_items', it.toMap());
    }
  }

  Future<void> updateOrderStatus(String id, String status) async {
    final db = await database;
    await db.update(
      'orders',
      {'status': status, 'updated_at': nowMs(), 'dirty': 1},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// Removes one item from an order (e.g. it is out of stock) and keeps
  /// the order totals + item count consistent. The order is marked dirty so
  /// the change syncs to every device of the vendor.
  Future<void> deleteOrderItem(String orderId, int itemId) async {
    final db = await database;
    await db.delete('order_items', where: 'id = ?', whereArgs: [itemId]);
    final remaining = await db.query('order_items', where: 'order_id = ?', whereArgs: [orderId]);
    var total = 0.0;
    for (final r in remaining) {
      total += ((r['rate'] as num? ?? 0).toDouble()) * ((r['qty'] as int? ?? 1));
    }
    await db.update(
      'orders',
      {'items_count': remaining.length, 'total': total, 'updated_at': nowMs(), 'dirty': 1},
      where: 'id = ?',
      whereArgs: [orderId],
    );
  }

  /// Order history is retained for 1 month: older orders (and their item
  /// snapshots) are dropped so the phone never fills up. Product deletion
  /// never touches order items, so history stays complete until this purge.
  Future<void> purgeOldOrders() async {
    final db = await database;
    final cutoff = nowMs() - 31 * 24 * 3600 * 1000;
    final old = await db.query('orders', where: 'created_at < ?', whereArgs: [cutoff]);
    for (final o in old) {
      await db.delete('order_items', where: 'order_id = ?', whereArgs: [o['id']]);
    }
    await db.delete('orders', where: 'created_at < ?', whereArgs: [cutoff]);
  }

  Future<void> clearOrderDirty(String id) async {
    final db = await database;
    await db.update('orders', {'dirty': 0}, where: 'id = ?', whereArgs: [id]);
  }

  /// Applies an order pulled from Firestore. Local wins if it is newer or
  /// still waiting to be pushed (dirty).
  Future<bool> upsertOrderRemote(Map<String, dynamic> orderRow, List<Map<String, dynamic>> itemRows) async {
    final db = await database;
    final id = orderRow['id'] as String;
    final remoteUpdated = (orderRow['updated_at'] as int? ?? 0);
    final rows = await db.query('orders', where: 'id = ?', whereArgs: [id]);
    if (rows.isNotEmpty) {
      final local = rows.first;
      final localUpdated = (local['updated_at'] as int? ?? 0);
      final localDirty = (local['dirty'] as int? ?? 0) == 1;
      if (localUpdated >= remoteUpdated || localDirty) return false;
    }
    final data = Map<String, dynamic>.from(orderRow)..['dirty'] = 0;
    await db.insert('orders', data, conflictAlgorithm: ConflictAlgorithm.replace);

    // Item snapshots (photo, name, rate, qty) are the ORDER HISTORY -
    // they must survive even when the product was later deleted from
    // the catalog. The remote copy replaces them, EXCEPT when the remote
    // has no items while the order row itself says items should exist
    // (a partial/failed push on another device): then the local history
    // wins and is kept as is.
    final localItems = await db.query('order_items', where: 'order_id = ?', whereArgs: [id]);
    final remoteCount = (orderRow['items_count'] as int? ?? 0);
    if (itemRows.isEmpty && localItems.isNotEmpty && remoteCount > 0) {
      return true; // keep the local item snapshots
    }
    await db.delete('order_items', where: 'order_id = ?', whereArgs: [id]);
    for (final it in itemRows) {
      await db.insert(
        'order_items',
        Map<String, dynamic>.from(it)..['order_id'] = id,
      );
    }
    return true;
  }

  // ------------------------------------------------------------------
  // Remote apply (categories / subcategories / products)
  // ------------------------------------------------------------------

  Future<void> upsertCategoryRemote(Map<String, dynamic> m) async {
    await _upsertEntityRemote('categories', 'category', m);
  }

  Future<void> upsertSubcategoryRemote(Map<String, dynamic> m) async {
    await _upsertEntityRemote('subcategories', 'subcategory', m);
  }

  Future<void> upsertProductRemote(Map<String, dynamic> m) async {
    await _upsertEntityRemote('products', 'product', m);
  }

  Future<void> _upsertEntityRemote(String table, String type, Map<String, dynamic> m) async {
    final db = await database;
    final id = m['id'] as String;
    final data = Map<String, dynamic>.from(m);
    final remoteUpdated = (data['updated_at'] as int? ?? 0);
    final rows = await db.query(table, where: 'id = ?', whereArgs: [id]);

    if (rows.isNotEmpty) {
      final local = rows.first;
      final localUpdated = (local['updated_at'] as int? ?? 0);
      if (localUpdated >= remoteUpdated) return;

      final remoteDeleted = (data['deleted'] as int? ?? 0) == 1;
      final localDeleted = (local['deleted'] as int? ?? 0) == 1;
      if (remoteDeleted && !localDeleted) {
        // Deleted on another device: keep a recovery snapshot locally.
        await _addTombstone(type, Map<String, dynamic>.from(local), (local['name'] ?? '') as String);
      }
      final remoteB64 = data['photo_base64'] as String?;
      if (remoteB64 != null && remoteB64.isNotEmpty && remoteB64 != (local['photo_base64'] as String?)) {
        final rel = await ImageStore.saveFromBase64(remoteB64);
        if (rel != null) {
          await ImageStore.deleteRel(local['photo_path'] as String?);
          data['photo_path'] = rel;
        }
      }
      data['dirty'] = 0;
      await db.update(table, data, where: 'id = ?', whereArgs: [id]);
    } else {
      if ((data['deleted'] as int? ?? 0) == 1) return;
      final rel = await ImageStore.saveFromBase64(data['photo_base64'] as String?);
      if (rel != null) data['photo_path'] = rel;
      data['dirty'] = 0;
      await db.insert(table, data, conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }

  // ------------------------------------------------------------------
  // Recently deleted (tombstones, 30 day recovery)
  // ------------------------------------------------------------------

  Future<void> _addTombstone(String type, Map<String, dynamic> row, String name) async {
    final db = await database;
    await db.insert('tombstones', {
      'entity_type': type,
      'entity_id': (row['id'] ?? '').toString(),
      'name': name,
      'snapshot': jsonEncode(row),
      'deleted_at': nowMs(),
    });
  }

  Future<void> addTombstone(String type, Map<String, dynamic> row, String name) async {
    await _addTombstone(type, row, name);
  }

  Future<List<Tombstone>> tombstones() async {
    final db = await database;
    final rows = await db.query('tombstones', orderBy: 'deleted_at DESC', limit: 200);
    return rows.map(Tombstone.fromMap).toList();
  }

  /// Raw snapshots of deleted products (Recently Deleted), keyed by
  /// product id - used to recover the photo of a product that was deleted
  /// from the catalog but still appears in an old order.
  Future<Map<String, Map<String, dynamic>>> productTombstoneSnapshots() async {
    final db = await database;
    final rows = await db.query('tombstones', where: "entity_type = 'product'", limit: 200);
    final out = <String, Map<String, dynamic>>{};
    for (final r in rows) {
      final id = (r['entity_id'] ?? '') as String;
      if (out.containsKey(id)) continue;
      try {
        out[id] = Map<String, dynamic>.from(jsonDecode(r['snapshot'] as String) as Map);
      } catch (_) {}
    }
    return out;
  }

  /// Restores a tombstoned row: un-deletes it locally and marks it dirty so
  /// the resurrection syncs to every device of the vendor.
  Future<String> restoreTombstone(int tombId) async {
    final db = await database;
    final rows = await db.query('tombstones', where: 'id = ?', whereArgs: [tombId]);
    if (rows.isEmpty) return 'Nothing to restore';
    final t = rows.first;
    final type = t['entity_type'] as String;
    Map<String, dynamic> snap;
    try {
      snap = Map<String, dynamic>.from(jsonDecode(t['snapshot'] as String) as Map);
    } catch (_) {
      return 'Restore failed';
    }
    snap['deleted'] = 0;
    snap['dirty'] = 1;
    snap['updated_at'] = nowMs();

    // Make sure the private image file still exists (re-save from base64).
    if (snap['photo_path'] != null) {
      final f = File(ImageStore.absPathOf(snap['photo_path'] as String));
      if (!f.existsSync()) {
        final rel = await ImageStore.saveFromBase64(snap['photo_base64'] as String?);
        if (rel != null) snap['photo_path'] = rel;
      }
    }

    final table = switch (type) {
      'category' => 'categories',
      'subcategory' => 'subcategories',
      'product' => 'products',
      _ => '',
    };
    if (table.isEmpty) return 'Unknown item type';
    await db.insert(table, snap, conflictAlgorithm: ConflictAlgorithm.replace);
    await db.delete('tombstones', where: 'id = ?', whereArgs: [tombId]);
    return 'ok';
  }

  Future<void> deleteTombstone(int id) async {
    final db = await database;
    await db.delete('tombstones', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> clearTombstones() async {
    final db = await database;
    await db.delete('tombstones');
  }

  /// Vendor isolation on shared phones: wipes EVERYTHING (catalog,
  /// orders, cart, tombstones) plus the stored photo files. Called when
  /// a different vendor email signs in on this phone, so one vendor can
  /// never see another vendor's data or images.
  Future<void> wipeAll() async {
    final db = await database;
    await db.delete('categories');
    await db.delete('subcategories');
    await db.delete('products');
    await db.delete('cart_items');
    await db.delete('orders');
    await db.delete('order_items');
    await db.delete('tombstones');
    await ImageStore.clearAll();
  }

  /// Tombstones older than 30 days are dropped (and their private image
  /// files are cleaned up) so storage does not grow forever.
  Future<void> purgeOldTombstones() async {
    final db = await database;
    final cutoff = nowMs() - 30 * 24 * 3600 * 1000;
    final old = await db.query('tombstones', where: 'deleted_at < ?', whereArgs: [cutoff]);
    for (final t in old) {
      if (t['entity_type'] == 'product') {
        try {
          final snap = jsonDecode(t['snapshot'] as String) as Map<String, dynamic>;
          await ImageStore.deleteRel(snap['photo_path'] as String?);
        } catch (_) {}
      }
    }
    await db.delete('tombstones', where: 'deleted_at < ?', whereArgs: [cutoff]);
  }
}
