import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:outlet/data/image_store.dart';
import 'package:outlet/data/local_db.dart';
import 'package:outlet/models.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart' show Sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Photo integrity tests for the local-first sync stack. These cover the
/// three real-world regressions plus the v4 repair migration:
///
///  1. A remote stock toggle (same photo, newer updatedAt) must KEEP the
///     local photo file + base64 - it used to null photo_path.
///  2. A local edit from a LEAN object must keep the stored photo_base64
///     - whole-row INSERT OR REPLACE used to wipe it.
///  3. New AND pulled order items must show their photo: each line owns a
///     private file copy, and pulled base64 is materialised into a file.
///  4. The repair migration rebuilds files from base64 and marks
///     file-only rows dirty so their cloud photo is re-pushed.
///  5. A REAL v1.0.26-build30 database (user_version 2, where cart_items
///     / order_items have no photo_path column yet) upgrades to v4: the
///     v2/v3 schema migrations run FIRST, the photo repair LAST - the
///     repair-first order used to throw "no such column: photo_path"
///     inside openDatabase, so the app could not open its own data.
///  6. Two-device repair propagation: the re-pushed healed photo reaches
///     the other phone (same generation, photo columns only) while a
///     healthy photo and a NEWER local edit on that phone stay untouched.
///  7. The delete paths (cart item removal, cart clear, order item
///     delete, remote order update, old-order purge) drop photo files
///     that lost their last reference - and keep files still shared.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('outlet_photos_');
    await ImageStore.useRootForTest(root.path);
    // Private database file for THIS test file only: parallel test
    // isolates must never share or delete each other's database.
    await LocalDb.I
        .useDatabaseFileForTest(p.join(root.path, 'outlet_v1.db'));
    try {
      await databaseFactory.deleteDatabase(LocalDb.databasePathForTest!);
    } catch (_) {}
  });

  tearDown(() async {
    await LocalDb.I.resetForTest();
  });

  // Small byte payload - the store only does file IO + base64, it never
  // decodes the image, so any bytes work as a "photo".
  final Uint8List photoBytes =
      Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 4, 0xFF, 0xD9]);
  final String b64 = base64Encode(photoBytes);

  Product productOf(String id, {String? photoPath, String? photoBase64}) =>
      Product(
        id: id,
        subcategoryId: 'sub_1',
        name: 'Kurta',
        rate: 100,
        photoPath: photoPath,
        photoBase64: photoBase64,
        updatedAt: 1000,
      );

  test('remote stock toggle keeps the local photo (same base64)', () async {
    final rel = await ImageStore.saveFromBase64(b64);
    expect(rel, isNotNull);
    await LocalDb.I
        .upsertProduct(productOf('prd_1', photoPath: rel, photoBase64: b64));

    // Another phone toggled stock out and pushed. The remote doc carries
    // the SAME photo and - like every remote doc - NO photo_path (paths
    // are device-local). This used to null the local photo_path.
    await LocalDb.I.upsertProductRemote({
      'id': 'prd_1',
      'subcategory_id': 'sub_1',
      'name': 'Kurta',
      'rate': 100.0,
      'sizes': '[]',
      'variants': '[]',
      'variant_qty': '{}',
      'stockout_variants': '[]',
      'photo_path': null,
      'photo_base64': b64,
      'stock_out': 1,
      'deleted': 0,
      'updated_at': 2000,
    });

    final row = await LocalDb.I.fullRowOf('products', 'prd_1');
    expect(row['stock_out'], 1, reason: 'the actual change must apply');
    expect(row['photo_path'], rel, reason: 'same photo - file must be kept');
    expect(row['photo_base64'], b64, reason: 'base64 must be kept');
    expect(File(ImageStore.absPathOf(rel!)).existsSync(), isTrue);
  });

  test('remote update with NO photo keeps the local photo', () async {
    final rel = await ImageStore.saveFromBase64(b64);
    await LocalDb.I
        .upsertProduct(productOf('prd_2', photoPath: rel, photoBase64: b64));

    // Legacy doc / push without a photo payload: null must never erase
    // the local photo (there is no "remove photo" action in the app).
    await LocalDb.I.upsertProductRemote({
      'id': 'prd_2',
      'subcategory_id': 'sub_1',
      'name': 'Kurta',
      'rate': 120.0,
      'sizes': '[]',
      'variants': '[]',
      'variant_qty': '{}',
      'stockout_variants': '[]',
      'photo_path': null,
      'photo_base64': null,
      'stock_out': 0,
      'deleted': 0,
      'updated_at': 3000,
    });

    final row = await LocalDb.I.fullRowOf('products', 'prd_2');
    expect(row['rate'], 120.0);
    expect(row['photo_path'], rel);
    expect(row['photo_base64'], b64);
  });

  test('local lean-object edit keeps the stored photo_base64', () async {
    final rel = await ImageStore.saveFromBase64(b64);
    await LocalDb.I
        .upsertProduct(productOf('prd_3', photoPath: rel, photoBase64: b64));

    // The provider's setStockOut writes ONLY the changed columns now.
    await LocalDb.I.updateEntityColumns(
        'products', 'prd_3', {'stock_out': 1, 'updated_at': 4000});

    final row = await LocalDb.I.fullRowOf('products', 'prd_3');
    expect(row['stock_out'], 1);
    expect(row['dirty'], 1);
    expect(row['photo_base64'], b64, reason: 'lean edit must not wipe base64');
    expect(row['photo_path'], rel);
  });

  test('new order item owns a private photo file copy', () async {
    // Product file -> cart copy -> order item copy (three separate files).
    final prodRel = await ImageStore.saveFromBase64(b64);
    final cartRel = await ImageStore.copyRel(prodRel);
    final itemRel = await ImageStore.copyRel(cartRel);
    expect(cartRel, isNot(prodRel));
    expect(itemRel, isNot(cartRel));

    final o = Order(
      id: 'ORD1',
      customerName: 'Ashok',
      shopName: '',
      city: '',
      address: '',
      mobile: '',
      status: 'new',
      total: 200,
      itemsCount: 1,
      createdAt: 1,
      updatedAt: 1,
      dirty: true,
      items: [
        OrderItem(
          orderId: 'ORD1',
          productId: 'prd_1',
          name: 'Kurta',
          rate: 100,
          variant: 'A',
          qty: 2,
          photoPath: itemRel,
        ),
      ],
    );
    await LocalDb.I.insertOrder(o);

    final items = await LocalDb.I.orderItems('ORD1');
    expect(items.single.photoPath, itemRel);
    expect(File(ImageStore.absPathOf(itemRel!)).existsSync(), isTrue);

    // The product's file lifecycle (replace / remote update / purge) must
    // never take the order history's photo with it.
    await ImageStore.deleteRel(prodRel);
    await ImageStore.deleteRel(cartRel);
    expect(File(ImageStore.absPathOf(itemRel)).existsSync(), isTrue);
    expect(items.single.photoBase64, isNull,
        reason: 'lean order list query never hauls base64');
  });

  test('pulled order item saves its base64 photo as a private file',
      () async {
    // Item doc pulled from Firestore: base64 only, no local path.
    final changed = await LocalDb.I.upsertOrderRemote({
      'id': 'ORD2',
      'customer_name': 'Bhavesh',
      'shop_name': '',
      'city': '',
      'address': '',
      'mobile': '',
      'note': '',
      'status': 'new',
      'total': 200.0,
      'items_count': 1,
      'created_at': 1,
      'updated_at': 5000,
      'dirty': 0,
    }, [
      {
        'product_id': 'prd_1',
        'name': 'Kurta',
        'rate': 100.0,
        'size': '',
        'variant': 'A',
        'qty': 2,
        'photo_base64': b64,
      },
    ]);
    expect(changed, isTrue);

    final items = await LocalDb.I.orderItems('ORD2');
    final path = items.single.photoPath;
    expect(path, isNotNull,
        reason: 'pulled base64 must be materialised into a file');
    expect(File(ImageStore.absPathOf(path!)).existsSync(), isTrue);
  });

  test('repair rebuilds files from base64 and re-pushes file-only rows',
      () async {
    // Damaged row A: base64 present, file missing (path nulled by the
    // old sync bug).
    await LocalDb.I
        .upsertProduct(productOf('prd_a', photoPath: null, photoBase64: b64));
    // Damaged row B: file present, base64 wiped by an old lean-object
    // INSERT OR REPLACE.
    final relB = await ImageStore.saveFromBase64(b64);
    await LocalDb.I
        .upsertProduct(productOf('prd_b', photoPath: relB, photoBase64: null));

    await LocalDb.I.repairPhotoIntegrity();

    final a = await LocalDb.I.fullRowOf('products', 'prd_a');
    expect(a['photo_path'], isNotNull,
        reason: 'file must be rebuilt from base64');
    expect(File(ImageStore.absPathOf(a['photo_path'] as String)).existsSync(),
        isTrue);

    final b = await LocalDb.I.fullRowOf('products', 'prd_b');
    expect(b['photo_base64'], b64, reason: 'base64 refilled from the file');
    expect(b['dirty'], 1, reason: 'cloud photo may be null - must re-push');
  });

  test('a real v1.0.26-build30 (v2) database upgrades to v4: repair runs AFTER the schema', () async {
    // Build the EXACT schema commit 17aeb66 ("v1.0.26+30", DB version 2)
    // shipped: cart_items / order_items hold photo_base64 but have NO
    // photo_path column yet. Any real phone that installed that build has
    // exactly this database on disk today.
    final dbPath = LocalDb.databasePathForTest!;
    await LocalDb.I.resetForTest();
    try {
      await databaseFactory.deleteDatabase(dbPath);
    } catch (_) {}

    final old = await databaseFactory.openDatabase(dbPath);
    await old.execute('''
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
    await old.execute('''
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
    await old.execute('''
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
    await old.execute('''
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
    await old.execute('''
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
    await old.execute('''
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
    await old.execute('''
      CREATE TABLE tombstones (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        entity_type TEXT NOT NULL,
        entity_id TEXT NOT NULL,
        name TEXT DEFAULT '',
        snapshot TEXT NOT NULL,
        deleted_at INTEGER NOT NULL
      )
    ''');

    // Realistic v2 data, including every kind of damaged photo row the v4
    // repair exists for - plus one corrupt row that must be skipped
    // WITHOUT failing the migration.
    await old.insert('products', {
      'id': 'prd_file_gone',
      'subcategory_id': 'sub_1',
      'name': 'Kurta Filegone',
      'rate': 250.0,
      'sizes': '[]',
      'variants': '[]',
      'variant_qty': '{}',
      'stockout_variants': '[]',
      'photo_path': 'images/img_missing.jpg', // dangling path
      'photo_base64': b64,
      'stock_out': 0,
      'deleted': 0,
      'dirty': 0,
      'updated_at': 5000,
    });
    // File present, base64 wiped (old lean-object INSERT OR REPLACE bug).
    const okRel = 'images/img_v2_ok.jpg';
    File(p.join(root.path, okRel)).writeAsBytesSync(photoBytes);
    await old.insert('products', {
      'id': 'prd_base64_gone',
      'subcategory_id': 'sub_1',
      'name': 'Kurta Base64gone',
      'rate': 300.0,
      'sizes': '[]',
      'variants': '[]',
      'variant_qty': '{}',
      'stockout_variants': '[]',
      'photo_path': okRel,
      'photo_base64': null,
      'stock_out': 0,
      'deleted': 0,
      'dirty': 0,
      'updated_at': 5000,
    });
    // Corrupt payload: this ONE row must never abort the migration.
    await old.insert('products', {
      'id': 'prd_corrupt',
      'subcategory_id': 'sub_1',
      'name': 'Kurta Corrupt',
      'rate': 310.0,
      'sizes': '[]',
      'variants': '[]',
      'variant_qty': '{}',
      'stockout_variants': '[]',
      'photo_path': null,
      'photo_base64': '%%%not-base64-at-all%%%',
      'stock_out': 0,
      'deleted': 0,
      'dirty': 0,
      'updated_at': 5000,
    });
    await old.insert('cart_items', {
      'product_id': 'prd_file_gone',
      'name': 'Kurta Filegone',
      'rate': 250.0,
      'size': 'M',
      'variant': 'A',
      'qty': 2,
      'photo_base64': b64, // v2 rows: base64 only, NO path column
    });
    await old.insert('orders', {
      'id': 'ORD_V2',
      'customer_name': 'Chagan',
      'shop_name': '',
      'city': '',
      'address': '',
      'mobile': '',
      'note': 'v2 note',
      'status': 'packed',
      'total': 500.0,
      'items_count': 1,
      'created_at': 6000,
      'updated_at': 6000,
      'dirty': 0,
    });
    await old.insert('order_items', {
      'order_id': 'ORD_V2',
      'product_id': 'prd_file_gone',
      'name': 'Kurta Filegone',
      'rate': 250.0,
      'size': 'M',
      'variant': 'A',
      'qty': 2,
      'photo_base64': b64,
    });
    await old.execute('PRAGMA user_version = 2');
    await old.close();

    // The current app (DB version 5) opens it: onUpgrade(2 -> 5) must
    // run the v2/v3 SCHEMA migrations first and the v4 photo repair LAST
    // (the v5 inbound_imports table is additive and order-independent).
    // With the repair-first order this threw "no such column: photo_path"
    // inside openDatabase - the app could not open its own data at all.
    final db = await LocalDb.I.database;

    // The schema arrived at v5, with the v3 photo_path columns in place.
    expect(Sqflite.firstIntValue(await db.rawQuery('PRAGMA user_version')), 5);
    for (final t in ['cart_items', 'order_items']) {
      final cols = (await db.rawQuery('PRAGMA table_info($t)'))
          .map((c) => c['name'] as String)
          .toSet();
      expect(cols, contains('photo_path'),
          reason: 'v3 migration must run before the repair walks $t');
    }

    // base64 without a file -> file rebuilt, data preserved.
    final a = await LocalDb.I.fullRowOf('products', 'prd_file_gone');
    expect(a['photo_path'], isNotNull);
    expect(a['photo_path'], isNot('images/img_missing.jpg'));
    expect(
        File(ImageStore.absPathOf(a['photo_path'] as String)).existsSync(),
        isTrue);
    expect(a['name'], 'Kurta Filegone');
    expect(a['rate'], 250.0);

    // file without base64 -> base64 refilled, row re-pushed (dirty).
    final ok = await LocalDb.I.fullRowOf('products', 'prd_base64_gone');
    expect(ok['photo_base64'], b64);
    expect(ok['dirty'], 1,
        reason: 'cloud photo may be null - must be re-pushed');

    // The corrupt row was skipped, and the migration STILL completed
    // (everything above proves it) - one bad row never fails the upgrade.
    final bad = await LocalDb.I.fullRowOf('products', 'prd_corrupt');
    expect(bad['photo_path'], isNull, reason: 'undecodable base64 is skipped');

    // v2 cart / order rows (base64 only) got their private files.
    final cart = await LocalDb.I.cartItems();
    expect(cart.single.photoPath, isNotNull);
    expect(
        File(ImageStore.absPathOf(cart.single.photoPath!)).existsSync(), isTrue);
    final items = await LocalDb.I.orderItems('ORD_V2');
    expect(items.single.photoPath, isNotNull);
    expect(
        File(ImageStore.absPathOf(items.single.photoPath!)).existsSync(),
        isTrue);
    expect(items.single.name, 'Kurta Filegone');
  });

  test('repair propagation: the healed photo reaches the other phone without overwriting edits', () async {
    // ---------------- Device A ----------------
    // A file-only row (base64 wiped by the old lean-object replace bug).
    // The repair refills the base64 and marks the row dirty so the healed
    // photo is re-pushed to the cloud.
    final relA = await ImageStore.saveFromBase64(b64);
    await LocalDb.I.upsertProduct(
        productOf('prd_heal', photoPath: relA, photoBase64: null));
    await LocalDb.I.repairPhotoIntegrity();

    final healedA = await LocalDb.I.fullRowOf('products', 'prd_heal');
    expect(healedA['photo_base64'], b64, reason: 'repair refilled base64');
    expect(healedA['dirty'], 1, reason: 'repair marked the row for re-push');

    // What device A pushes after the repair - exactly what _pushProducts
    // loads, one row at a time: file first, the DB column as fallback.
    final pushedB64 = await ImageStore.base64OfRel(healedA['photo_path'] as String?) ??
        await LocalDb.I.photoBase64For('products', 'prd_heal');
    expect(pushedB64, b64);

    // The repair never bumps updated_at, so the re-push lands as the SAME
    // generation (updated_at 1000). rate/name are deliberately different
    // below: the heal on the other phone may ONLY touch the photo columns.
    Map<String, dynamic> cloudDoc(String id) => {
          'id': id,
          'subcategory_id': 'sub_1',
          'name': 'Kurta Renamed On A',
          'rate': 999.0,
          'sizes': '[]',
          'variants': '[]',
          'variant_qty': '{}',
          'stockout_variants': '[]',
          'photo_path': null, // remote docs carry no device-local path
          'photo_base64': pushedB64,
          'stock_out': 1,
          'deleted': 0,
          'updated_at': 1000,
        };

    // ---------------- Device B ----------------
    // A fresh phone: fresh DB + fresh image store - the healed FILE from
    // device A does not exist here, only the dangling row path left from
    // the original pull.
    await LocalDb.I.resetForTest();
    try {
      await databaseFactory.deleteDatabase(LocalDb.databasePathForTest!);
    } catch (_) {}
    final rootB = await Directory.systemTemp.createTemp('outlet_photos_b_');
    await ImageStore.useRootForTest(rootB.path);

    // Damaged row: same generation, path dangling on this phone, no base64.
    await LocalDb.I
        .upsertProduct(productOf('prd_heal', photoPath: relA));
    // Healthy photo: same-generation doc must not touch it.
    final relB = await ImageStore.saveFromBase64(b64);
    await LocalDb.I
        .upsertProduct(productOf('prd_healthy', photoPath: relB, photoBase64: b64));
    // NEWER local edit on this phone: must win over the same-generation doc.
    await LocalDb.I.upsertProduct(Product(
      id: 'prd_newer',
      subcategoryId: 'sub_1',
      name: 'Kurta Newer Edit',
      rate: 250,
      photoPath: null,
      stockOut: true,
      dirty: true,
      updatedAt: 2000,
    ));

    // The pull applies the healed (same-generation) docs.
    await LocalDb.I.upsertProductRemote(cloudDoc('prd_heal'));
    await LocalDb.I.upsertProductRemote(cloudDoc('prd_healthy'));
    await LocalDb.I.upsertProductRemote(cloudDoc('prd_newer'));

    // Broken photo HEALED - and not a single other column overwritten:
    // rate stays 100 (not the doc's 999), name stays, stock stays 0.
    final b1 = await LocalDb.I.fullRowOf('products', 'prd_heal');
    expect(b1['photo_path'], isNot(relA),
        reason: 'a fresh private file must be materialised');
    expect(
        File(ImageStore.absPathOf(b1['photo_path'] as String)).existsSync(),
        isTrue);
    expect(b1['photo_base64'], b64);
    expect(b1['rate'], 100.0,
        reason: 'heal must never overwrite a non-photo column');
    expect(b1['name'], 'Kurta');
    expect(b1['stock_out'], 0);
    expect(b1['dirty'], 0, reason: 'a pure heal must not storm a re-push');

    // Healthy photo untouched.
    final b2 = await LocalDb.I.fullRowOf('products', 'prd_healthy');
    expect(b2['photo_path'], relB);
    expect(b2['rate'], 100.0);

    // Newer local edit untouched.
    final b3 = await LocalDb.I.fullRowOf('products', 'prd_newer');
    expect(b3['rate'], 250.0);
    expect(b3['name'], 'Kurta Newer Edit');
    expect(b3['updated_at'], 2000);
    expect(b3['stock_out'], 1);
    expect(b3['dirty'], 1);
  });

  test('delete paths drop unreferenced photo files and keep shared ones', () async {
    // A file shared by the product row, a cart line and an order line
    // (legacy rows used to share the product's file): every delete path
    // must keep it alive until the LAST reference is gone.
    final shared = await ImageStore.saveFromBase64(b64);
    await LocalDb.I
        .upsertProduct(productOf('prd_shared', photoPath: shared, photoBase64: b64));
    final cartRel = await ImageStore.copyRel(shared);
    final orderRel = await ImageStore.copyRel(shared);
    expect(cartRel, isNot(shared));
    expect(orderRel, isNot(shared));

    await LocalDb.I.insertCartItem(CartItem(
      productId: 'prd_shared',
      name: 'Kurta',
      rate: 100,
      size: 'M',
      variant: 'A',
      qty: 1,
      photoPath: cartRel,
    ));
    await LocalDb.I.insertOrder(Order(
      id: 'ORD_C',
      customerName: 'Raja',
      shopName: '',
      city: '',
      address: '',
      mobile: '',
      status: 'new',
      total: 100,
      itemsCount: 1,
      createdAt: 1,
      updatedAt: 1,
      dirty: true,
      items: [
        OrderItem(
          orderId: 'ORD_C',
          productId: 'prd_shared',
          name: 'Kurta',
          rate: 100,
          variant: 'A',
          qty: 1,
          photoPath: orderRel,
        ),
      ],
    ));

    bool exists(String? rel) =>
        rel != null && File(ImageStore.absPathOf(rel)).existsSync();

    // Cart item removal (qty to 0 also removes the row): the cart line's
    // PRIVATE file goes, the shared product file stays.
    final cartRow = (await LocalDb.I.cartItems()).single;
    await LocalDb.I.updateCartQty(cartRow.dbId!, 0);
    expect(exists(cartRel), isFalse,
        reason: 'the cart line owned this private file');
    expect(exists(shared), isTrue, reason: 'the product row still uses it');

    // Cart clear: another private cart file is dropped with its row.
    final cartRel2 = await ImageStore.copyRel(shared);
    await LocalDb.I.insertCartItem(CartItem(
      productId: 'prd_shared',
      name: 'Kurta',
      rate: 100,
      size: 'L',
      variant: 'B',
      qty: 1,
      photoPath: cartRel2,
    ));
    await LocalDb.I.clearCart();
    expect(exists(cartRel2), isFalse);
    expect(exists(shared), isTrue);

    // Order item delete: the order line's private file goes.
    final itemRow = (await LocalDb.I.orderItems('ORD_C')).single;
    await LocalDb.I.deleteOrderItem('ORD_C', itemRow.dbId!);
    expect(exists(orderRel), isFalse);

    // Remote order update replacing the items: the OLD item file from a
    // previous pull is dropped, the new item gets its own private file.
    final oldItemRel = await ImageStore.saveFromBase64(b64);
    await LocalDb.I.insertOrder(Order(
      id: 'ORD_R',
      customerName: 'Raja',
      shopName: '',
      city: '',
      address: '',
      mobile: '',
      status: 'new',
      total: 150,
      itemsCount: 1,
      createdAt: 1,
      updatedAt: 100,
      dirty: false,
      items: [
        OrderItem(
          orderId: 'ORD_R',
          productId: 'prd_shared',
          name: 'Kurta',
          rate: 150,
          variant: 'A',
          qty: 1,
          photoPath: oldItemRel,
        ),
      ],
    ));
    expect(exists(oldItemRel), isTrue);
    // Another device updated the order; the pulled items arrive as base64.
    final replaced = await LocalDb.I.upsertOrderRemote({
      'id': 'ORD_R',
      'customer_name': 'Raja',
      'shop_name': '',
      'city': '',
      'address': '',
      'mobile': '',
      'note': '',
      'status': 'packed',
      'total': 150.0,
      'items_count': 1,
      'created_at': 1,
      'updated_at': 90000,
      'dirty': 0,
    }, [
      {
        'product_id': 'prd_shared',
        'name': 'Kurta',
        'rate': 150.0,
        'size': '',
        'variant': 'A',
        'qty': 1,
        'photo_base64': b64,
      },
    ]);
    expect(replaced, isTrue);
    expect(exists(oldItemRel), isFalse,
        reason: 'the replaced item owned this private file');
    final appliedItems = await LocalDb.I.orderItems('ORD_R');
    expect(appliedItems.single.photoPath, isNotNull);
    expect(appliedItems.single.photoPath, isNot(oldItemRel));
    expect(exists(appliedItems.single.photoPath), isTrue);

    // Old-order purge: a month-old, packed, clean order and its private
    // item file are dropped together.
    final purgeRel = await ImageStore.saveFromBase64(b64);
    await LocalDb.I.insertOrder(Order(
      id: 'ORD_OLD',
      customerName: 'Old',
      shopName: '',
      city: '',
      address: '',
      mobile: '',
      status: 'packed',
      total: 100,
      itemsCount: 1,
      createdAt: 1,
      updatedAt: 1,
      dirty: false,
      items: [
        OrderItem(
          orderId: 'ORD_OLD',
          productId: 'prd_shared',
          name: 'Kurta',
          rate: 100,
          variant: 'A',
          qty: 1,
          photoPath: purgeRel,
        ),
      ],
    ));
    await LocalDb.I.purgeOldOrders();
    expect(exists(purgeRel), isFalse,
        reason: 'the purged item owned this private file');
    expect((await LocalDb.I.orderItems('ORD_OLD')), isEmpty);

    // The shared product file survived every path above.
    expect(exists(shared), isTrue);
  });
}
