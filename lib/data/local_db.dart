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
  /// test FILES in parallel isolates s, and all of them used to open the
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
          'address': '',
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
