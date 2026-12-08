import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:outlet/data/image_store.dart';
import 'package:outlet/data/local_db.dart';
import 'package:outlet/models.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Incoming (share-link) order acceptance:
///  - accepting imports the inbound order as a NORMAL local order
///    (status 'new', dirty, items with qty/rate) ready to sync;
///  - accepting TWICE (double tap / retry) can never create a second
///    order - the inbound_imports dedupe row is written in the same
///    transaction;
///  - the inbound order id maps to the local order id.
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('outlet_inbound_');
    await ImageStore.useRootForTest(root.path);
    await LocalDb.I
        .useDatabaseFileForTest(p.join(root.path, 'outlet_v1.db'));
    try {
      await databaseFactory.deleteDatabase(LocalDb.databasePathForTest!);
    } catch (_) {}
  });

  tearDown(() async {
    await LocalDb.I.resetForTest();
  });

  InboundOrder makeInbound({String address = ''}) => InboundOrder(
        id: 'inb_abc',
        orderNumber: 'INB26120711041234',
        customerName: 'Ramesh',
        shopName: 'Novelty Stores',
        city: 'Anjar',
        address: address,
        mobile: '9876543210',
        note: 'evening delivery',
        status: 'new',
        total: 350,
        createdAt: DateTime(2026, 12, 7, 11, 4).millisecondsSinceEpoch,
        items: [
          const InboundItem(
              productId: 'p1', name: 'Tee', rate: 100, variant: 'A', qty: 2),
          const InboundItem(
              productId: 'p2', name: 'Cap', rate: 50, variant: '', qty: 3),
        ],
      );

  test('accepting an inbound order creates ONE normal local order',
      () async {
    final localId = await LocalDb.I.importInboundOrder(makeInbound());
    expect(localId, 'INB26120711041234');

    final orders = await LocalDb.I.allOrders();
    expect(orders.length, 1);
    final o = orders.single;
    expect(o.id, 'INB26120711041234');
    expect(o.customerName, 'Ramesh');
    expect(o.shopName, 'Novelty Stores');
    expect(o.city, 'Anjar');
    expect(o.mobile, '9876543210');
    expect(o.note, 'evening delivery');
    expect(o.status, 'new');
    expect(o.total, 350);
    expect(o.itemsCount, 2);
    expect(o.dirty, true); // ready to sync to the vendor's cloud

    final items = await LocalDb.I.orderItems(o.id);
    expect(items.length, 2);
    expect(items.first.name, 'Tee');
    expect(items.first.variant, 'A');
    expect(items.first.qty, 2);
    expect(items.first.rate, 100);
    expect(items.last.qty, 3);
  });

  test('double accept NEVER duplicates the order (dedupe row)', () async {
    final first = await LocalDb.I.importInboundOrder(makeInbound());
    final second = await LocalDb.I.importInboundOrder(makeInbound());

    expect(second, first); // same local order id, no duplicate
    final orders = await LocalDb.I.allOrders();
    expect(orders.length, 1);
    expect(await LocalDb.I.inboundImportedAs('inb_abc'), first);
  });

  test('two DIFFERENT inbound orders become two orders', () async {
    final a = await LocalDb.I.importInboundOrder(makeInbound());
    final bInbound = InboundOrder.fromMap({
      ...makeInbound().toMap(),
      'id': 'inb_xyz',
      'orderNumber': 'INB26120711045678',
    });
    final b = await LocalDb.I.importInboundOrder(bInbound);
    expect(b, isNot(a));
    expect(b, 'INB26120711045678');
    expect((await LocalDb.I.allOrders()).length, 2);
  });

  test('an order id clash with an existing order gets a unique suffix',
      () async {
    // Pre-existing local order with the SAME id the inbound will use.
    final now = DateTime.now().millisecondsSinceEpoch;
    await LocalDb.I.insertOrder(Order(
      id: 'INB26120711041234',
      customerName: 'Counter',
      shopName: 'Counter',
      city: 'Anjar',
      address: '',
      mobile: '',
      note: '',
      status: 'new',
      total: 1,
      itemsCount: 0,
      createdAt: now,
      updatedAt: now,
      items: const [],
    ));
    final localId = await LocalDb.I.importInboundOrder(makeInbound());
    expect(localId, isNot('INB26120711041234'));
    expect((await LocalDb.I.allOrders()).length, 2);
  });

  test('item photos are snapshotted from the local catalog when present',
      () async {
    // A local product with a real photo file -> the imported order item
    // keeps its own private copy (like placeOrder does).
    final imgDir = Directory(p.join(root.path, 'images'));
    await imgDir.create(recursive: true);
    final src = File(p.join(imgDir.path, 'img_src.jpg'));
    await src.writeAsBytes(List.filled(64, 7));
    await LocalDb.I.upsertProduct(Product(
      id: 'p1',
      subcategoryId: 'sub_1',
      name: 'Tee',
      rate: 100,
      photoPath: 'images/img_src.jpg',
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    ));

    final localId = await LocalDb.I.importInboundOrder(makeInbound());
    final items = await LocalDb.I.orderItems(localId);
    expect(items.first.photoPath, isNotNull);
    expect(items.first.photoPath, isNot('images/img_src.jpg')); // own copy
  });

  test('the optional checkout Address is imported into the local order',
      () async {
    final localId = await LocalDb.I
        .importInboundOrder(makeInbound(address: 'Shop 12, Main Bazaar'));
    final o = (await LocalDb.I.allOrders()).single;
    expect(o.id, localId);
    expect(o.address, 'Shop 12, Main Bazaar');

    // Round-trips through the map form too (Firestore shape).
    final remapped = InboundOrder.fromMap({
      ...makeInbound(address: 'Main bazaar, shop 12').toMap(),
      'id': 'inb_other',
    });
    expect(remapped.address, 'Main bazaar, shop 12');

    // Older orders (before the address field existed) keep working.
    final legacy = InboundOrder.fromMap(makeInbound().toMap()..remove('address'));
    expect(legacy.address, '');
  });

  test('orderItemPhotoPaths returns the lean photo paths of an order',
      () async {
    final imgDir = Directory(p.join(root.path, 'images'));
    await imgDir.create(recursive: true);
    final src = File(p.join(imgDir.path, 'img_src.jpg'));
    await src.writeAsBytes(List.filled(64, 7));
    await LocalDb.I.upsertProduct(Product(
      id: 'p1',
      subcategoryId: 'sub_1',
      name: 'Tee',
      rate: 100,
      photoPath: 'images/img_src.jpg',
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    ));
    final localId = await LocalDb.I.importInboundOrder(makeInbound());

    final paths = await LocalDb.I.orderItemPhotoPaths(localId);
    expect(paths.length, 1); // only p1 has a photo
    expect(paths.first, isNot('images/img_src.jpg')); // the private copy
    expect(paths.first, contains('images'));
  });
}
