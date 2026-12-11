import 'dart:convert';
import 'dart:io';

import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart' as p;

import '../models.dart';
import 'image_store.dart';
import 'order_merge.dart';

/// Local-first database. Every daily action (browsing, cart, orders,
/// inventory edits) reads and writes here instantly - no network needed.
class LocalDb {
  LocalDb._();
  static final LocalDb I = LocalDb._();

  Database? _db;

  /// LEAN projections used by every list query. `photo_base64` (up to
  /// 900 KB per row) is deliberately absent: 1000 products used to put
  /// ~100 MB of base64 in the heap on every reload. The file is the
  /// source of truth; the base64 column is read one row at a time only
  /// for a Firestore push or a missing-file fallback.
  static const List<String> _categoryCols = [
    'id', 'name', 'photo_path', 'sort_index', 'deleted', 'dirty', 'updated_at'
  ];
  static const List<String> _subcategoryCols = [
    'id', 'category_id', 'name', 'photo_path', 'sort_index', 'deleted',
    'dirty', 'updated_at'
  ];
  static const List<String> _productCols = [
    'id', 'subcategory_id', 'name', 'rate', 'sizes', 'variants',
    'variant_qty', 'stockout_variants', 'photo_path', 'stock_out', 'deleted',
    'dirty', 'updated_at'
  ];
  static const List<String> _cartCols = [
    'id', 'product_id', 'name', 'rate', 'size', 'variant', 'qty', 'photo_path'
  ];
  static const List<String> _orderCols = [
    'id', 'customer_name', 'shop_name', 'city', 'address', 'mobile', 'note',
    'status', 'total', 'items_count', 'created_at', 'updated_at', 'dirty'
  ];
  static const List<String> _orderItemCols = [
    'id', 'order_id', 'product_id', 'name', 'rate', 'size', 'variant', 'qty',
    'photo_path'
  ];

  Future<Database> get database async {
    _db ??= await _open();
    return _db!;
  }

  /// Tests only: database FILE PATH override. `flutter test` runs the
  /// test FILES in parallel isolates, and all of them used to open the
  /// SAME `outlet_v1.db` inside the shared working directory: one
  /// file's setUp/tearDown deleted the database another file was
  /// still holding open, and sqlite3 failed with
  /// "attempt to write a readonly database (1032)". Each test file
  /// points this at a database inside its own private temp directory
  /// instead. Production never sets it: null = the normal
  /// databases-directory path below.
  static String? databasePathForTest;

  /// Tests only: open [path] (a private temp file) from now on and
  /// forget any cached handle. Call this again to switch files.
  Future<void> useDatabaseFileForTest(String path) async {
    databasePathForTest = path;
    await resetForTest();
  }

  /// Tests only: close and forget the cached handle so the next access
  /// opens a fresh database file.
  Future<void> resetForTest() async {
    final db = _db;
    _db = null;
    if (db != null && db.isOpen) {
      await db.close();
    }
  }

  Future<Database> _open() async {
    await ImageStore.init();
    // The override makes parallel `flutter test` isolates use one
    // private database per test FILE; production keeps the shared
    // databases-directory path untouched.
    final path = databasePathForTest ??
        p.join(await getDatabasesPath(), 'outlet_v1.db');
    return openDatabase(
      path,
      version: 5,
      onUpgrade: (db, oldVersion, newVersion) async {
        // ORDER MATTERS: schema migrations FIRST, the photo repair LAST.
        // A v1.0.26-build30 database is at user_version 2 where
        // cart_items / order_items have NO photo_path column yet. The
        // repair reads those columns, so running it before the v2/v3
        // migrations threw "no such column" and openDatabase failed -
        // the app could not open its own data at all. v2 and v3 must
        // finish building the schema before the repair walks it.
        if (oldVersion < 2) {
          // v2: per-variant default quantity, per-variant out-of-stock
          // labels and the order customer note.
          // Each ALTER is guarded: a partially-applied migration (crash
          // mid-upgrade, disk full) must never brick the app with a
          // duplicate-column error on the next open.
          final prodCols = await db.rawQuery('PRAGMA table_info(products)');
          if (!prodCols.any((c) => c['name'] == 'variant_qty')) {
            await db.execute("ALTER TABLE products ADD COLUMN variant_qty TEXT DEFAULT '{}'");
          }
          if (!prodCols.any((c) => c['name'] == 'stockout_variants')) {
            await db.execute("ALTER TABLE products ADD COLUMN stockout_variants TEXT DEFAULT '[]'");
          }
          final ordCols = await db.rawQuery('PRAGMA table_info(orders)');
          if (!ordCols.any((c) => c['name'] == 'note')) {
            await db.execute("ALTER TABLE orders ADD COLUMN note TEXT DEFAULT ''");
          }
        }
        if (oldVersion < 3) {
          // v3: cart / order line items keep the photo as a FILE path,
          // so list queries no longer haul base64 into memory.
          for (final t in ['cart_items', 'order_items']) {
            final cols = await db.rawQuery('PRAGMA table_info($t)');
            if (!cols.any((c) => c['name'] == 'photo_path')) {
              await db.execute('ALTER TABLE $t ADD COLUMN photo_path TEXT');
            }
          }
        }
        if (oldVersion < 4) {
          // v4: photo integrity repair. Sync bugs used to leave rows with
          // a base64 but no file, or a file but no base64 (and a cloud
          // copy that may have been overwritten with null). Rebuild the
          // missing half and re-push rows whose cloud photo is at risk.
          // Best-effort by design: a repair failure must never stop the
          // schema upgrade - the database still opens and the damaged
          // rows can be repaired again later via repairPhotoIntegrity().
          try {
            await _repairPhotoIntegrity(db);
          } catch (_) {}
        }
        if (oldVersion < 5) {
          // v5: share-link feature. inbound_imports records which
          // customer web orders have already been imported locally, so
          // an inbound order can never be imported twice (dedupe row is
          // written in the SAME transaction as the order itself).
          await db.execute('''
            CREATE TABLE IF NOT EXISTS inbound_imports (
              inbound_id TEXT PRIMARY KEY,
              order_id TEXT NOT NULL,
              imported_at INTEGER NOT NULL
            )
          ''');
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
            photo_path TEXT,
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
            photo_path TEXT,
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
        await db.execute('''
          CREATE TABLE inbound_imports (
            inbound_id TEXT PRIMARY KEY,
            order_id TEXT NOT NULL,
            imported_at INTEGER NOT NULL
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
      columns: _categoryCols,
      where: 'deleted = 0',
      orderBy: 'sort_index ASC, name COLLATE NOCASE ASC',
    );
    return rows.map(Category.fromMap).toList();
  }

  Future<List<Subcategory>> activeSubcategories() async {
    final db = await database;
    final rows = await db.query(
      'subcategories',
      columns: _subcategoryCols,
      where: 'deleted = 0',
      orderBy: 'sort_index ASC, name COLLATE NOCASE ASC',
    );
    return rows.map(Subcategory.fromMap).toList();
  }

  Future<List<Product>> activeProducts() async {
    final db = await database;
    final rows = await db.query(
      'products',
      columns: _productCols,
      where: 'deleted = 0',
      orderBy: 'updated_at DESC',
    );
    return rows.map(Product.fromMap).toList();
  }

  Future<List<Category>> dirtyCategories() async {
    final db = await database;
    final rows = await db.query('categories',
        columns: _categoryCols, where: 'dirty = 1', limit: 300);
    return rows.map(Category.fromMap).toList();
  }

  Future<List<Subcategory>> dirtySubcategories() async {
    final db = await database;
    final rows = await db.query('subcategories',
        columns: _subcategoryCols, where: 'dirty = 1', limit: 300);
    return rows.map(Subcategory.fromMap).toList();
  }

  Future<List<Product>> dirtyProducts() async {
    final db = await database;
    final rows = await db.query('products',
        columns: _productCols, where: 'dirty = 1', limit: 300);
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

  /// Clears the dirty flag ONLY if the row was not edited while the sync
  /// request was in flight. An edit bumps `updated_at`; without this guard
  /// a slow `set()` followed by clearDirty would swallow the newer edit and
  /// it would never reach Firestore. Returns true when the flag was cleared.
  Future<bool> clearDirty(String table, String id, int expectedUpdatedAt) async {
    final db = await database;
    final n = await db.update(
      table,
      {'dirty': 0},
      where: 'id = ? AND updated_at = ? AND dirty = 1',
      whereArgs: [id, expectedUpdatedAt],
    );
    return n > 0;
  }

  /// ONE row's base64, loaded only for a Firestore push or when the
  /// photo file is missing. Never call this in a list loop.
  Future<String?> photoBase64For(String table, String id) async {
    if (!const {'categories', 'subcategories', 'products'}.contains(table)) {
      return null;
    }
    final db = await database;
    final rows = await db.query(table,
        columns: ['photo_base64'], where: 'id = ?', whereArgs: [id], limit: 1);
    if (rows.isEmpty) return null;
    return rows.first['photo_base64'] as String?;
  }

  Future<String?> orderItemPhotoBase64(int itemId) async {
    final db = await database;
    final rows = await db.query('order_items',
        columns: ['photo_base64'], where: 'id = ?', whereArgs: [itemId], limit: 1);
    if (rows.isEmpty) return null;
    return rows.first['photo_base64'] as String?;
  }

  // ------------------------------------------------------------------
  // Cart
  // ------------------------------------------------------------------

  Future<List<CartItem>> cartItems() async {
    final db = await database;
    final rows = await db.query('cart_items',
        columns: _cartCols, orderBy: 'id ASC');
    return rows.map(CartItem.fromMap).toList();
  }

  Future<CartItem?> findCartMerge(String productId, String size, String variant) async {
    final db = await database;
    final rows = await db.query(
      'cart_items',
      columns: _cartCols,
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
      // qty 0 removes the row - its private photo file would be orphaned
      // (cart lines own their own copy since v3). Delete the file only
      // when nothing else references it.
      final old = await db.query('cart_items',
          columns: ['photo_path'], where: 'id = ?', whereArgs: [id], limit: 1);
      await db.delete('cart_items', where: 'id = ?', whereArgs: [id]);
      if (old.isNotEmpty) {
        await _deletePhotoIfUnreferenced(db, old.first['photo_path'] as String?);
      }
    } else {
      await db.update('cart_items', {'qty': qty}, where: 'id = ?', whereArgs: [id]);
    }
  }

  Future<void> deleteCartItem(int id) async {
    final db = await database;
    final old = await db.query('cart_items',
        columns: ['photo_path'], where: 'id = ?', whereArgs: [id], limit: 1);
    await db.delete('cart_items', where: 'id = ?', whereArgs: [id]);
    if (old.isNotEmpty) {
      await _deletePhotoIfUnreferenced(db, old.first['photo_path'] as String?);
    }
  }

  Future<void> clearCart() async {
    final db = await database;
    // Collect the files BEFORE the rows are gone, then drop the ones no
    // other row (another cart line, an order item, a catalog row) needs.
    final paths = (await db.query('cart_items', columns: ['photo_path']))
        .map((r) => r['photo_path'] as String?)
        .where((pp) => pp != null && pp.isNotEmpty)
        .toList();
    await db.delete('cart_items');
    for (final rel in paths) {
      await _deletePhotoIfUnreferenced(db, rel);
    }
  }

  // ------------------------------------------------------------------
  // Orders
  // ------------------------------------------------------------------

  Future<List<Order>> allOrders() async {
    final db = await database;
    final rows = await db.query('orders',
        columns: _orderCols, orderBy: 'created_at DESC');
    return rows.map(Order.fromMap).toList();
  }

  Future<List<OrderItem>> orderItems(String orderId) async {
    final db = await database;
    final rows = await db.query('order_items',
        columns: _orderItemCols,
        where: 'order_id = ?',
        whereArgs: [orderId]);
    return rows.map(OrderItem.fromMap).toList();
  }

  Future<List<Order>> dirtyOrders() async {
    final db = await database;
    final rows = await db.query('orders',
        columns: _orderCols, where: 'dirty = 1', limit: 100);
    final out = <Order>[];
    for (final r in rows) {
      final items = await orderItems(r['id'] as String);
      out.add(Order.fromMap(r, items: items));
    }
    return out;
  }

  /// Rows still waiting to be pushed to Firestore. Shown by the sync
  /// pill so a permanently failing push (e.g. offline for hours) is
  /// VISIBLE to the vendor instead of silently retried forever.
  Future<int> pendingSyncCount() async {
    final db = await database;
    var n = 0;
    for (final t in ['categories', 'subcategories', 'products', 'orders']) {
      final c =
          Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM $t WHERE dirty = 1'));
      n += c ?? 0;
    }
    return n;
  }

  /// True when the local catalog has no live rows at all. SyncService
  /// uses this to detect a lost cache (app update, DB repair, storage
  /// cleanup) while the sync cursor survived, and then performs one full
  /// re-pull instead of leaving the vendor on an empty catalog forever.
  Future<bool> isCatalogEmpty() async {
    final db = await database;
    for (final t in ['categories', 'subcategories', 'products']) {
      final c = Sqflite.firstIntValue(
          await db.rawQuery('SELECT COUNT(*) FROM $t WHERE deleted = 0'));
      if ((c ?? 0) > 0) return false;
    }
    return true;
  }

  /// True when an order id already exists (order ids must be unique -
  /// a collision used to merge two different orders into one).
  Future<bool> orderExists(String id) async {
    final db = await database;
    final rows = await db.query('orders', where: 'id = ?', whereArgs: [id], limit: 1);
    return rows.isNotEmpty;
  }

  /// Inserts an order and ALL its items in ONE transaction: a process
  /// kill mid-save can never leave a half-written order behind (the
  /// sync loop used to push exactly such truncated orders).
  Future<void> insertOrder(Order o) async {
    final db = await database;
    // The collision wipe below replaces the previous line items - collect
    // their photo files so none is orphaned. Files are deleted only AFTER
    // the transaction commits, and only when still unreferenced (the new
    // items may legitimately reuse the same paths).
    final stalePaths = (await db.query('order_items',
            columns: ['photo_path'], where: 'order_id = ?', whereArgs: [o.id]))
        .map((r) => r['photo_path'] as String?)
        .where((pp) => pp != null && pp.isNotEmpty)
        .toList();
    await db.transaction((txn) async {
      // Collision safety: wipe any stale rows with this id first.
      await txn.delete('order_items', where: 'order_id = ?', whereArgs: [o.id]);
      await txn.insert('orders', o.toMap(), conflictAlgorithm: ConflictAlgorithm.replace);
      for (final it in o.items) {
        await txn.insert('order_items', it.toMap());
      }
    });
    for (final rel in stalePaths) {
      await _deletePhotoIfUnreferenced(db, rel);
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

  /// Imports an INBOUND (customer web) order into the local orders table
  /// as a normal order, ready to pack and sync. IDEMPOTENT by design:
  /// the inbound_imports dedupe row is written in the SAME transaction
  /// as the order, so accepting twice (double tap, two screens, a
  /// re-delivered notification) can never create a duplicate order.
  /// Returns the LOCAL order id (existing one on a repeat import).
  Future<String> importInboundOrder(InboundOrder o) async {
    final db = await database;
    return db.transaction((txn) async {
      final dup = await txn.query('inbound_imports',
          where: 'inbound_id = ?', whereArgs: [o.id], limit: 1);
      if (dup.isNotEmpty) return dup.first['order_id'] as String;

      // Local id: the inbound order number, with a unique suffix if an
      // order with that id already exists (same safety as placeOrder).
      var id = o.orderNumber;
      for (var i = 0; i < 5; i++) {
        final clash = await txn
            .query('orders', where: 'id = ?', whereArgs: [id], limit: 1);
        if (clash.isEmpty) break;
        id = '${o.orderNumber}_${i + 1}';
      }
      final now = nowMs();
      await txn.insert(
        'orders',
        {
          'id': id,
          'customer_name': o.customerName,
          'shop_name': o.shopName,
          'city': o.city,
          'address': o.address,
          'mobile': o.mobile,
          'note': o.note,
          'status': 'new',
          'total': o.total,
          'items_count': o.itemsCount,
          'created_at': o.createdAt > 0 ? o.createdAt : now,
          'updated_at': now,
          'dirty': 1,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      for (final it in o.items) {
        // Snapshot the product photo from the local catalog (same as
        // placeOrder): the packed order shows photos even if the
        // product is edited or deleted afterwards. No cloud copy is
        // created - the file is the source of truth.
        final prodRow = await txn.query('products',
            columns: ['photo_path'],
            where: 'id = ?',
            whereArgs: [it.productId],
            limit: 1);
        final prodPhoto = prodRow.isNotEmpty
            ? prodRow.first['photo_path'] as String?
            : null;
        final photoPath = prodPhoto != null
            ? await ImageStore.copyRel(prodPhoto)
            : null;
        await txn.insert('order_items', {
          'order_id': id,
          'product_id': it.productId,
          'name': it.name,
          'rate': it.rate,
          'size': it.size,
          'variant': it.variant,
          'qty': it.qty,
          'photo_path': photoPath,
          'photo_base64': null,
        });
      }
      await txn.insert(
        'inbound_imports',
        {'inbound_id': o.id, 'order_id': id, 'imported_at': now},
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
      return id;
    });
  }

  /// Local order id an inbound order was imported as (null = not yet).
  Future<String?> inboundImportedAs(String inboundId) async {
    final db = await database;
    final rows = await db.query('inbound_imports',
        where: 'inbound_id = ?', whereArgs: [inboundId], limit: 1);
    if (rows.isEmpty) return null;
    return rows.first['order_id'] as String?;
  }

  /// LEAN photo paths of an order's line items (up to [limit] non-empty
  /// ones, in insertion order). Used by the order-list card strips so a
  /// vendor can identify an order by its product photos WITHOUT opening
  /// it: one tiny indexed query per card, never any photo_base64.
  Future<List<String>> orderItemPhotoPaths(String orderId,
      {int limit = 3}) async {
    final db = await database;
    final rows = await db.query('order_items',
        columns: ['photo_path'],
        where: 'order_id = ?',
        whereArgs: [orderId],
        orderBy: 'id ASC');
    final out = <String>[];
    for (final r in rows) {
      final p = r['photo_path'] as String?;
      if (p != null && p.isNotEmpty) {
        out.add(p);
        if (out.length >= limit) break;
      }
    }
    return out;
  }

  /// Changes one line item's quantity and recalculates the order totals +
  /// item count in ONE transaction. The order is marked dirty so every
  /// device sees the corrected quantity.
  Future<void> updateOrderItemQty(String orderId, int itemId, int qty) async {
    if (qty < 1) return;
    final db = await database;
    await db.transaction((txn) async {
      await txn.update(
        'order_items',
        {'qty': qty},
        where: 'id = ? AND order_id = ?',
        whereArgs: [itemId, orderId],
      );
      final rows =
          await txn.query('order_items', where: 'order_id = ?', whereArgs: [orderId]);
      var total = 0.0;
      for (final r in rows) {
        total += ((r['rate'] as num? ?? 0).toDouble()) *
            ((r['qty'] as int? ?? 1));
      }
      await txn.update(
        'orders',
        {
          'items_count': rows.length,
          'total': total,
          'updated_at': nowMs(),
          'dirty': 1,
        },
        where: 'id = ?',
        whereArgs: [orderId],
      );
    });
  }

  /// Removes one item from an order (e.g. it is out of stock) and keeps
  /// the order totals + item count consistent. The order is marked dirty so
  /// the change syncs to every device of the vendor. The removed item's
  /// private photo file is cleaned up when nothing references it anymore.
  Future<void> deleteOrderItem(String orderId, int itemId) async {
    final db = await database;
    final old = await db.query('order_items',
        columns: ['photo_path'], where: 'id = ?', whereArgs: [itemId], limit: 1);
    await db.transaction((txn) async {
      await txn.delete('order_items', where: 'id = ?', whereArgs: [itemId]);
      final remaining =
          await txn.query('order_items', where: 'order_id = ?', whereArgs: [orderId]);
      var total = 0.0;
      for (final r in remaining) {
        total += ((r['rate'] as num? ?? 0).toDouble()) * ((r['qty'] as int? ?? 1));
      }
      await txn.update(
        'orders',
        {'items_count': remaining.length, 'total': total, 'updated_at': nowMs(), 'dirty': 1},
        where: 'id = ?',
        whereArgs: [orderId],
      );
    });
    if (old.isNotEmpty) {
      await _deletePhotoIfUnreferenced(db, old.first['photo_path'] as String?);
    }
  }

  /// Order history is retained for 1 month: older orders (and their item
  /// snapshots) are dropped so the phone never fills up. Product deletion
  /// never touches order items, so history stays complete until this purge.
  /// The purged line items' private photo files are collected before the
  /// transaction and cleaned up afterwards (still reference-guarded).
  Future<void> purgeOldOrders() async {
    final db = await database;
    final cutoff = nowMs() - 31 * 24 * 3600 * 1000;
    // NEVER purge work that is still pending (dirty) or an order that is
    // not packed yet. An unpacked old order is still live shop work even
    // if its createdAt is a month old; deleting it would lose an order.
    const purgeWhere = 'created_at < ? AND dirty = 0 AND status != ?';
    final args = [cutoff, 'new'];
    final purgedPaths = (await db.rawQuery(
            'SELECT oi.photo_path AS pp FROM order_items oi '
            'WHERE oi.order_id IN (SELECT id FROM orders WHERE $purgeWhere)',
            args))
        .map((r) => r['pp'] as String?)
        .where((pp) => pp != null && pp.isNotEmpty)
        .toList();
    await db.transaction((txn) async {
      await txn.delete('order_items',
          where: 'order_id IN (SELECT id FROM orders WHERE $purgeWhere)',
          whereArgs: args);
      await txn.delete('orders', where: purgeWhere, whereArgs: args);
    });
    for (final rel in purgedPaths) {
      await _deletePhotoIfUnreferenced(db, rel);
    }
  }

  Future<bool> clearOrderDirty(String id, int expectedUpdatedAt) async {
    final db = await database;
    final n = await db.update(
      'orders',
      {'dirty': 0},
      where: 'id = ? AND updated_at = ? AND dirty = 1',
      whereArgs: [id, expectedUpdatedAt],
    );
    return n > 0;
  }

  /// Applies an order pulled from Firestore.
  ///
  /// - Local wins when it is NEWER (its edit has not been pushed yet).
  /// - A DIRTY local copy vs a NEWER remote copy used to return early
  ///   without adopting anything, which left the two phones permanently
  ///   different. It now MERGES instead (newer fields win, status is
  ///   monotonic, the merged result is re-pushed) - see order_merge.dart.
  Future<bool> upsertOrderRemote(Map<String, dynamic> orderRow, List<Map<String, dynamic>> itemRows) async {
    final db = await database;
    final id = orderRow['id'] as String;
    final remoteUpdated = (orderRow['updated_at'] as int? ?? 0);
    final rows = await db.query('orders', where: 'id = ?', whereArgs: [id]);
    Map<String, dynamic> data;
    if (rows.isNotEmpty) {
      final local = rows.first;
      final localUpdated = (local['updated_at'] as int? ?? 0);
      final localDirty = (local['dirty'] as int? ?? 0) == 1;
      if (localUpdated >= remoteUpdated) return false;
      if (localDirty) {
        // Conflict: this phone has unsaved edits, but the remote copy is
        // newer. Merge so neither phone stays diverged forever.
        data = mergeDirtyOrderWithRemote(local, orderRow);
      } else {
        data = Map<String, dynamic>.from(orderRow)..['dirty'] = 0;
      }
    } else {
      data = Map<String, dynamic>.from(orderRow)..['dirty'] = 0;
    }
    // The remote copy replaces the local item history - collect the old
    // line items' photo files first so none is orphaned. Files are only
    // deleted AFTER the transaction commits and only when still
    // unreferenced (a kept/legacy row may share the same file).
    final oldItemPaths = (await db.query('order_items',
            columns: ['photo_path'], where: 'order_id = ?', whereArgs: [id]))
        .map((r) => r['photo_path'] as String?)
        .where((pp) => pp != null && pp.isNotEmpty)
        .toList();
    var itemsReplaced = false;
    // Replace the order row and its item history in ONE transaction, so
    // a crash mid-apply can never destroy the local order history.
    await db.transaction((txn) async {
      await txn.insert('orders', data, conflictAlgorithm: ConflictAlgorithm.replace);

      // Item snapshots (photo, name, rate, qty) are the ORDER HISTORY -
      // they must survive even when the product was later deleted from
      // the catalog. The remote copy replaces them, EXCEPT when the remote
      // has no items while the order row itself says items should exist
      // (a partial/failed push on another device): then the local history
      // wins and is kept as is.
      final localItems =
          await txn.query('order_items', where: 'order_id = ?', whereArgs: [id]);
      final remoteCount = (orderRow['items_count'] as int? ?? 0);
      if (itemRows.isEmpty && localItems.isNotEmpty && remoteCount > 0) {
        return; // keep the local item snapshots
      }
      itemsReplaced = true;
      await txn.delete('order_items', where: 'order_id = ?', whereArgs: [id]);
      for (final it in itemRows) {
        final row = Map<String, dynamic>.from(it)..['order_id'] = id;
        // Pulled items arrive as base64 with no local file. Give EVERY
        // line item its OWN photo file: the lean list query (no base64
        // column) can then render it, and the product's file lifecycle
        // can never take the order history's photo with it.
        final path = row['photo_path'] as String?;
        final b64 = row['photo_base64'] as String?;
        final fileOk = path != null &&
            path.isNotEmpty &&
            File(ImageStore.absPathOf(path)).existsSync();
        if (!fileOk && b64 != null && b64.isNotEmpty) {
          final rel = await ImageStore.saveFromBase64(b64);
          if (rel != null) row['photo_path'] = rel;
        }
        await txn.insert('order_items', row);
      }
    });
    if (itemsReplaced) {
      for (final rel in oldItemPaths) {
        await _deletePhotoIfUnreferenced(db, rel);
      }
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
      if (localUpdated > remoteUpdated) return;
      if (localUpdated == remoteUpdated) {
        // SAME edit generation: the row fields are identical - but the
        // PHOTO can still differ. A repaired device re-pushes its healed
        // photo without bumping updated_at, so the vendor's other phones
        // receive it here. Adopt ONLY the photo columns, and only when
        // the local photo is actually broken (no file, nothing to show):
        // a healthy local photo is never touched, and every non-photo
        // field (name, rate, stock, ...) stays exactly as it is - so no
        // local edit of this generation can be overwritten either.
        final healed = await _healPhotoFromSameGeneration(data, local);
        if (healed != null) {
          await db.update(table, healed, where: 'id = ?', whereArgs: [id]);
        }
        return;
      }

      final remoteDeleted = (data['deleted'] as int? ?? 0) == 1;
      final localDeleted = (local['deleted'] as int? ?? 0) == 1;
      if (remoteDeleted && !localDeleted) {
        // Deleted on another device: keep a recovery snapshot locally.
        await _addTombstone(type, Map<String, dynamic>.from(local), (local['name'] ?? '') as String);
      }
      // Remote docs carry no photo_path (paths are device-local). Merge
      // the photo columns so an unchanged (or absent) remote photo never
      // wipes the local file - only a genuinely different remote photo
      // replaces it.
      final retire = await _mergePhotoColumns(data, local);
      data['dirty'] = 0;
      await db.update(table, data, where: 'id = ?', whereArgs: [id]);
      // Retire the replaced file only AFTER the row points to the new
      // one, and only when no cart/order line still references it.
      if (retire != null) {
        await _deletePhotoIfUnreferenced(db, retire);
      }
    } else {
      if ((data['deleted'] as int? ?? 0) == 1) return;
      final rel = await ImageStore.saveFromBase64(data['photo_base64'] as String?);
      if (rel != null) data['photo_path'] = rel;
      data['dirty'] = 0;
      await db.insert(table, data, conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }

  /// Decides the photo_path / photo_base64 columns for a remote update of
  /// an EXISTING local row. Returns the old relative path when that file
  /// was replaced and may be retired, else null.
  ///
  /// - Remote photo differs  -> write a NEW private file.
  /// - Remote photo identical-> KEEP the local file (a plain update used
  ///   to null photo_path and orphan the file).
  /// - Remote photo absent   -> KEEP the local photo (there is no
  ///   "remove photo" action anywhere; null must never erase it).
  Future<String?> _mergePhotoColumns(
      Map<String, dynamic> data, Map<String, dynamic> local) async {
    final remoteB64 = data['photo_base64'] as String?;
    final localB64 = local['photo_base64'] as String?;
    final localPath = local['photo_path'] as String?;
    final remoteHas = remoteB64 != null && remoteB64.isNotEmpty;
    final localFileOk = localPath != null &&
        localPath.isNotEmpty &&
        File(ImageStore.absPathOf(localPath)).existsSync();

    if (remoteHas && remoteB64 != localB64) {
      // Genuinely different photo (or the local file is gone): new file.
      final rel = await ImageStore.saveFromBase64(remoteB64);
      if (rel != null) {
        data['photo_path'] = rel;
        return (rel == localPath) ? null : localPath;
      }
      // Decode failed: keep whatever local photo still works.
      data['photo_path'] = localFileOk ? localPath : null;
      return null;
    }

    // Same photo, or the remote has none: the local photo survives.
    if (localFileOk) {
      data['photo_path'] = localPath;
    } else {
      final b64 = remoteB64 ?? localB64;
      final rel = (b64 == null || b64.isEmpty)
          ? null
          : await ImageStore.saveFromBase64(b64);
      data['photo_path'] = rel; // null only when nothing exists at all
    }
    // Keep whichever base64 the row already had - when the remote truly
    // carries a photo it is byte-identical here, so nothing is lost and
    // a null remote never wipes a stored base64.
    data['photo_base64'] = localB64 ?? remoteB64;
    return null;
  }

  /// Same-generation photo heal (repair propagation). The remote doc has
  /// the SAME updated_at as the local row - the row fields are identical,
  /// only the photo payload can differ (a repaired device re-pushed its
  /// healed photo without bumping updated_at). Returns ONLY the photo
  /// columns to write, or null when there is nothing to heal:
  /// - the remote carries no photo, or
  /// - the local photo is healthy (file exists).
  /// A row that still shows its photo is never touched, and because only
  /// photo_path / photo_base64 are returned, NO other field of the local
  /// row can change.
  Future<Map<String, dynamic>?> _healPhotoFromSameGeneration(
      Map<String, dynamic> remote, Map<String, dynamic> local) async {
    final remoteB64 = remote['photo_base64'] as String?;
    if (remoteB64 == null || remoteB64.isEmpty) return null;

    final localPath = local['photo_path'] as String?;
    final localFileOk = localPath != null &&
        localPath.isNotEmpty &&
        File(ImageStore.absPathOf(localPath)).existsSync();
    if (localFileOk) return null; // healthy local photo - keep it

    // The local photo is gone or unrenderable: materialise the remote
    // (repaired) photo as this device's own private file.
    final rel = await ImageStore.saveFromBase64(remoteB64);
    if (rel == null) return null; // decode failed - keep local state
    final healed = <String, dynamic>{
      'photo_path': rel,
      'photo_base64': (local['photo_base64'] as String?) ?? remoteB64,
    };
    return healed;
  }

  /// Deletes a retired photo file only when NO row anywhere still
  /// references it: cart/order lines (legacy rows used to share the
  /// product's file) AND the catalog rows themselves - a tombstone purge
  /// must never delete the live file of a product that still points at
  /// the same path.
  Future<void> _deletePhotoIfUnreferenced(Database db, String? rel) async {
    if (rel == null || rel.isEmpty) return;
    for (final t in [
      'categories',
      'subcategories',
      'products',
      'cart_items',
      'order_items',
    ]) {
      final c = Sqflite.firstIntValue(
          await db.rawQuery('SELECT COUNT(*) FROM $t WHERE photo_path = ?', [rel]));
      if ((c ?? 0) > 0) return; // still in use - keep the file
    }
    await ImageStore.deleteRel(rel);
  }

  // ------------------------------------------------------------------
  // Partial local updates (lean-object safe)
  // ------------------------------------------------------------------

  static const Set<String> _entityTables = {'categories', 'subcategories', 'products'};

  /// Updates ONLY the passed columns of one catalog row (dirty is always
  /// set; the caller passes its own `updated_at`). List queries hand out
  /// LEAN objects whose photo_base64 is null - writing such an object
  /// with INSERT OR REPLACE used to wipe the stored photo. Partial
  /// updates can never touch columns that are not explicitly passed.
  Future<void> updateEntityColumns(
      String table, String id, Map<String, dynamic> values) async {
    if (!_entityTables.contains(table)) {
      throw ArgumentError('unsupported table: $table');
    }
    final db = await database;
    final v = Map<String, dynamic>.from(values)..['dirty'] = 1;
    await db.update(table, v, where: 'id = ?', whereArgs: [id]);
  }

  /// FULL row (every column, including photo_base64) of one catalog
  /// entity - used for Recently Deleted snapshots so a restore can bring
  /// the photo back even when the file was cleaned up meanwhile.
  Future<Map<String, dynamic>> fullRowOf(String table, String id) async {
    if (!_entityTables.contains(table)) {
      throw ArgumentError('unsupported table: $table');
    }
    final db = await database;
    final rows = await db.query(table, where: 'id = ?', whereArgs: [id], limit: 1);
    if (rows.isEmpty) return <String, dynamic>{};
    return Map<String, dynamic>.from(rows.first);
  }

  // ------------------------------------------------------------------
  // Photo integrity repair (v4 migration, also callable directly)
  // ------------------------------------------------------------------

  /// Rebuilds the missing half of every damaged photo pair:
  /// - photo_path null / dangling + base64 present -> recreate the FILE;
  /// - file present + base64 null (wiped by an old lean-object replace)
  ///   -> refill base64 from the file. Catalog rows additionally get
  ///   dirty=1 so they are re-pushed: their cloud photo may have been
  ///   overwritten with null by the old pusher.
  ///
  /// Memory: a catalog can hold 1000 photos x ~900 KB of base64, so
  /// NO query here ever selects photo_base64 for more than ONE row at a
  /// time - the id scan selects only id (+ photo_path), and each row's
  /// base64 is fetched alone, only when that row actually needs it.
  ///
  /// Isolation: every table pass is schema-guarded (PRAGMA) and every
  /// row is wrapped in its own try/catch - one corrupt row (or one
  /// unexpected schema) skips itself and never aborts the migration.
  ///
  /// Idempotent: safe to run again any time.
  Future<void> repairPhotoIntegrity() async {
    final db = await database;
    await _repairPhotoIntegrity(db);
  }

  static const List<String> _photoTables = [
    'categories',
    'subcategories',
    'products',
    'cart_items',
    'order_items',
  ];

  Future<void> _repairPhotoIntegrity(Database db) async {
    for (final t in _photoTables) {
      try {
        await _repairTablePhotos(db, t);
      } catch (_) {
        // One unreadable table (unexpected schema, locked file) must not
        // abort the repair of the others.
      }
    }
  }

  Future<void> _repairTablePhotos(Database db, String t) async {
    final cols = (await db.rawQuery('PRAGMA table_info($t)'))
        .map((c) => c['name'] as String)
        .toSet();
    if (!cols.contains('photo_base64')) return;
    // cart_items / order_items gain photo_path only in v3 - a database
    // mid-upgrade (or an exotic old build) may not have it at all.
    final hasPathCol = cols.contains('photo_path');
    final isCatalog = _entityTables.contains(t);

    // Pass 1: base64 exists but the file does not -> recreate the file.
    // The scan below selects ids WITHOUT base64; each row's payload is
    // loaded alone, only when the file is actually missing. Catalog rows
    // are marked dirty for a one-time re-push: their cloud photo may
    // have been overwritten with null by the old pusher, and the repaired
    // photo must reach the vendor's other phones.
    final rows = await db.rawQuery(
        "SELECT id${hasPathCol ? ', photo_path' : ''} FROM $t "
        "WHERE photo_base64 IS NOT NULL AND photo_base64 != ''");
    for (final r in rows) {
      try {
        final path = hasPathCol ? (r['photo_path'] as String?) : null;
        final fileOk = path != null &&
            path.isNotEmpty &&
            File(ImageStore.absPathOf(path)).existsSync();
        if (fileOk) continue;
        // ONE row's base64, only now - never the whole table at once.
        final one = await db.query(t,
            columns: ['photo_base64'],
            where: 'id = ?',
            whereArgs: [r['id']],
            limit: 1);
        final b64 =
            one.isEmpty ? null : (one.first['photo_base64'] as String?);
        if (b64 == null || b64.isEmpty) continue;
        final rel = await ImageStore.saveFromBase64(b64);
        if (rel != null) {
          final v = <String, dynamic>{'photo_path': rel};
          if (isCatalog) v['dirty'] = 1; // re-push: cloud photo at risk
          await db.update(t, v, where: 'id = ?', whereArgs: [r['id']]);
        }
      } catch (_) {} // a single bad row never fails the migration
    }

    if (!hasPathCol) return;

    // Pass 2: file exists but base64 is null -> refill base64 from the
    // file (one row at a time). Catalog rows are also marked dirty for a
    // one-time re-push (the cloud copy of exactly these rows may have
    // been nulled).
    final rows2 = await db.rawQuery(
        "SELECT id, photo_path FROM $t "
        "WHERE photo_path IS NOT NULL AND photo_path != '' "
        "AND (photo_base64 IS NULL OR photo_base64 = '')");
    for (final r in rows2) {
      try {
        final path = r['photo_path'] as String;
        if (!File(ImageStore.absPathOf(path)).existsSync()) continue;
        final b64 = await ImageStore.base64OfRel(path);
        if (b64 == null || b64.isEmpty) continue;
        final v = <String, dynamic>{'photo_base64': b64};
        if (isCatalog) v['dirty'] = 1; // re-push: cloud photo at risk
        await db.update(t, v, where: 'id = ?', whereArgs: [r['id']]);
      } catch (_) {} // a single bad row never fails the migration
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

    // A restored child must never land in limbo: if its parent is
    // still deleted, restore the parent (from its own tombstone) first
    // - otherwise the child would be invisible everywhere AND gone
    // from Recently Deleted.
    if (type == 'subcategory') {
      final pid = snap['category_id'] as String? ?? '';
      final ok = pid.isEmpty ? false : await _ensureParentRestored('categories', 'category', pid);
      if (!ok) return 'Restore its parent category first (it is in this list below).';
    }
    if (type == 'product') {
      final pid = snap['subcategory_id'] as String? ?? '';
      final ok = pid.isEmpty ? false : await _ensureParentRestored('subcategories', 'subcategory', pid);
      if (!ok) return 'Restore its subcategory first (it is in this list below).';
    }

    await db.insert(table, snap, conflictAlgorithm: ConflictAlgorithm.replace);
    await db.delete('tombstones', where: 'id = ?', whereArgs: [tombId]);
    return 'ok';
  }

  /// True when the parent row is alive; if it is deleted, its own
  /// tombstone is restored first (recursively up the chain).
  Future<bool> _ensureParentRestored(String table, String entityType, String parentId) async {
    final db = await database;
    final rows = await db.query(table, where: 'id = ?', whereArgs: [parentId], limit: 1);
    if (rows.isNotEmpty && ((rows.first['deleted'] as int? ?? 0) == 0)) {
      return true;
    }
    final tombs =
        await db.query('tombstones', where: 'entity_type = ?', whereArgs: [entityType]);
    for (final tomb in tombs) {
      try {
        final s = jsonDecode(tomb['snapshot'] as String) as Map;
        if (s['id'] == parentId) {
          return await restoreTombstone(tomb['id'] as int) == 'ok';
        }
      } catch (_) {}
    }
    return false;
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
          // Only delete the photo file when no cart/order line still
          // points at it (legacy order rows used to share the product's
          // file - their photo must survive the purge).
          await _deletePhotoIfUnreferenced(db, snap['photo_path'] as String?);
        } catch (_) {}
      }
    }
    await db.delete('tombstones', where: 'deleted_at < ?', whereArgs: [cutoff]);
  }
}
