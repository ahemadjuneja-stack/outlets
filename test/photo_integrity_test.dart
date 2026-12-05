import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:outlet/data/image_store.dart';
import 'package:outlet/data/local_db.dart';
import 'package:outlet/models.dart';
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
    await LocalDb.I.resetForTest();
    try {
      await databaseFactory.deleteDatabase('outlet_v1.db');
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
}
