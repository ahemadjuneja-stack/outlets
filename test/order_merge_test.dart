import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:outlet/data/image_store.dart';
import 'package:outlet/data/local_db.dart';
import 'package:outlet/data/order_merge.dart';
import 'package:outlet/models.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Conflict rule for a DIRTY local order vs a NEWER remote copy
/// (fix #2). The old rule ("dirty local wins forever") left the two
/// phones permanently diverged: the remote copy was never adopted, the
/// stale local row was marked clean, and the pull cursor had already
/// moved past that document.
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('outlet_merge_');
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

  group('mergeOrderStatus (monotonic)', () {
    test('new stays new', () {
      expect(mergeOrderStatus('new', 'new'), 'new');
    });

    test('a pack on either phone survives', () {
      expect(mergeOrderStatus('packed', 'new'), 'packed');
      expect(mergeOrderStatus('new', 'packed'), 'packed');
    });

    test('a cancel always beats a concurrent pack', () {
      expect(mergeOrderStatus('cancelled', 'packed'), 'cancelled');
      expect(mergeOrderStatus('packed', 'cancelled'), 'cancelled');
      expect(mergeOrderStatus('new', 'cancelled'), 'cancelled');
    });

    test('equal statuses are kept', () {
      expect(mergeOrderStatus('packed', 'packed'), 'packed');
      expect(mergeOrderStatus('cancelled', 'cancelled'), 'cancelled');
    });
  });

  group('mergeDirtyOrderWithRemote', () {
    Map<String, dynamic> localRow({
      String status = 'packed',
      int updatedAt = 100,
      String note = 'old note',
      String customer = 'Rahul',
    }) =>
        {
          'id': 'ord_1',
          'customer_name': customer,
          'shop_name': 'Shop A',
          'city': 'Surat',
          'address': 'Ring Road',
          'mobile': '9876543210',
          'note': note,
          'status': status,
          'total': 500.0,
          'items_count': 2,
          'created_at': 50,
          'updated_at': updatedAt,
          'dirty': 1,
        };

    test('newer remote fields win, but the local pack is NOT lost', () {
      final merged = mergeDirtyOrderWithRemote(
        localRow(status: 'packed', updatedAt: 100),
        {
          ...localRow(status: 'new', updatedAt: 200, note: 'remote edit'),
          'dirty': 0,
        },
        now: () => 5000,
      );
      // remote's newer note edit is adopted...
      expect(merged['note'], 'remote edit');
      expect(merged['updated_at'], 5000);
      expect(merged['dirty'], 1, reason: 'differs from remote: re-pushed');
      // ...but the cancel/pack made on THIS phone survives the merge
      expect(merged['status'], 'packed');
    });

    test('identical content becomes the clean remote copy', () {
      final merged = mergeDirtyOrderWithRemote(
        localRow(status: 'packed', updatedAt: 100, note: 'same'),
        {
          ...localRow(status: 'packed', updatedAt: 200, note: 'same'),
          'dirty': 0,
        },
        now: () => 5000,
      );
      expect(merged['dirty'], 0, reason: 'nothing to re-push');
      expect(merged['updated_at'], 200, reason: 'remote generation wins');
      expect(merged['status'], 'packed');
    });

    test('a local cancel survives a newer remote pack', () {
      final merged = mergeDirtyOrderWithRemote(
        localRow(status: 'cancelled', updatedAt: 100),
        {
          ...localRow(status: 'packed', updatedAt: 200),
          'dirty': 0,
        },
        now: () => 5000,
      );
      expect(merged['status'], 'cancelled');
      expect(merged['dirty'], 1, reason: 'merged differs: must re-push');
    });
  });

  group('upsertOrderRemote (integration with LocalDb)', () {
    /// fullRowOf only supports catalog tables - read the order row
    /// straight from the (host-sqlite) database in these tests.
    Future<Map<String, dynamic>> orderRow(String id) async {
      final db = await LocalDb.I.database;
      final rows = await db.query('orders', where: 'id = ?', whereArgs: [id]);
      return rows.isEmpty ? <String, dynamic>{} : rows.first;
    }

    OrderItem item(String name, {String variant = ''}) => OrderItem(
          orderId: 'ord_1',
          productId: 'prd_1',
          name: name,
          rate: 100,
          variant: variant,
          qty: 2,
        );

    test('dirty local + newer remote: merge applies, no permanent fork',
        () async {
      // This phone: packed the order, edit still unsent (dirty).
      await LocalDb.I.insertOrder(Order(
        id: 'ord_1',
        customerName: 'Rahul',
        shopName: 'Shop A',
        city: 'Surat',
        address: 'Ring Road',
        mobile: '9876543210',
        note: 'old note',
        status: 'packed',
        total: 500,
        itemsCount: 1,
        createdAt: 50,
        updatedAt: 100,
        dirty: true,
        items: [item('Kurta')],
      ));
      // The other phone: edited the note and pushed (newer).
      final applied = await LocalDb.I.upsertOrderRemote({
        'id': 'ord_1',
        'customer_name': 'Rahul',
        'shop_name': 'Shop A',
        'city': 'Surat',
        'address': 'Ring Road',
        'mobile': '9876543210',
        'note': 'call before delivery',
        'status': 'new',
        'total': 500,
        'items_count': 1,
        'created_at': 50,
        'updated_at': 200,
      }, [
        {'product_id': 'prd_1', 'name': 'Kurta', 'rate': 100.0,
         'size': '', 'variant': '', 'qty': 2}
      ]);
      expect(applied, isTrue, reason: 'the remote copy must now be adopted');
      final row = await orderRow('ord_1');
      expect(row['note'], 'call before delivery',
          reason: 'the newer remote edit applies');
      expect(row['status'], 'packed',
          reason: 'the pack made on this phone is not lost');
      expect(row['dirty'], 1,
          reason: 'the merged result is re-pushed so the other phone '
              'converges too');
    });

    test('dirty local NEWER than remote: local wins, stays untouched',
        () async {
      await LocalDb.I.insertOrder(Order(
        id: 'ord_1',
        customerName: 'Rahul',
        shopName: '',
        city: '',
        address: '',
        mobile: '',
        note: '',
        status: 'new',
        total: 500,
        itemsCount: 1,
        createdAt: 50,
        updatedAt: 300,
        dirty: true,
        items: [item('Kurta')],
      ));
      final applied = await LocalDb.I.upsertOrderRemote({
        'id': 'ord_1',
        'customer_name': 'OLD NAME',
        'shop_name': '',
        'city': '',
        'address': '',
        'mobile': '',
        'note': '',
        'status': 'new',
        'total': 500,
        'items_count': 1,
        'created_at': 50,
        'updated_at': 200,
      }, [
        {'product_id': 'prd_1', 'name': 'Kurta', 'rate': 100.0,
         'size': '', 'variant': '', 'qty': 2}
      ]);
      expect(applied, isFalse);
      final row = await orderRow('ord_1');
      expect(row['customer_name'], 'Rahul');
      expect(row['dirty'], 1, reason: 'still waiting to be pushed');
    });

    test('remote with no items keeps the local item history', () async {
      await LocalDb.I.insertOrder(Order(
        id: 'ord_1',
        customerName: 'Rahul',
        shopName: '',
        city: '',
        address: '',
        mobile: '',
        note: '',
        status: 'new',
        total: 500,
        itemsCount: 1,
        createdAt: 50,
        updatedAt: 100,
        dirty: false,
        items: [item('Kurta')],
      ));
      await LocalDb.I.upsertOrderRemote({
        'id': 'ord_1',
        'customer_name': 'Rahul',
        'shop_name': '',
        'city': '',
        'address': '',
        'mobile': '',
        'note': '',
        'status': 'new',
        'total': 500,
        'items_count': 1,
        'created_at': 50,
        'updated_at': 200,
      }, const []);
      final items = await LocalDb.I.orderItems('ord_1');
      expect(items, hasLength(1));
      expect(items.first.name, 'Kurta');
    });
  });
}
