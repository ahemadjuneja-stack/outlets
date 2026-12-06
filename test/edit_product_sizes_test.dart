import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:outlet/data/image_store.dart';
import 'package:outlet/data/local_db.dart';
import 'package:outlet/data/sync_service.dart';
import 'package:outlet/models.dart';
import 'package:outlet/state/catalog_provider.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Fix #4: editing a product must CLEAR the legacy `sizes` field.
/// Old app versions populated `sizes`; the edit screen merges
/// `[...sizes, ...variants]` into the variant list, so a leftover
/// `sizes` row made the removed sizes reappear next to the new variant
/// labels - locally AND on every other phone after the push.
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('outlet_sizes_');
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
    // Cancel the 3s sync debounce timer updateProduct starts.
    SyncService.I.detach();
  });

  Product legacyProduct() => Product(
        id: 'prd_1',
        subcategoryId: 'sub_1',
        name: 'Kurta',
        rate: 100,
        sizes: const ['S', 'M'], // legacy labels from an old app version
        variants: const [],
        variantQty: const {},
        updatedAt: 1000,
      );

  test('updateProduct clears the legacy sizes column', () async {
    await LocalDb.I.upsertProduct(legacyProduct());

    final catalog = CatalogProvider();
    await catalog.reload();
    final p = catalog.productById('prd_1');
    expect(p, isNotNull);
    expect(p!.sizes, ['S', 'M'], reason: 'seeded with legacy sizes');

    await catalog.updateProduct(
      product: p,
      name: 'Kurta',
      rate: 120,
      subcategoryId: 'sub_1',
      variants: ['A', 'B'],
      variantQty: const {'A': 1, 'B': 2},
    );

    final row = await LocalDb.I.fullRowOf('products', 'prd_1');
    expect(row['sizes'], '[]',
        reason: 'the legacy sizes column must be cleared on edit');
    expect(row['variants'], '["A","B"]');
    expect(row['name'], 'Kurta');
    expect(row['rate'], 120.0);
  });

  test('the pushed remote map carries no legacy sizes either', () async {
    await LocalDb.I.upsertProduct(legacyProduct());

    final catalog = CatalogProvider();
    await catalog.reload();
    final p = catalog.productById('prd_1')!;

    await catalog.updateProduct(
      product: p,
      name: 'Kurta',
      rate: 120,
      subcategoryId: 'sub_1',
      variants: ['A'],
      variantQty: const {'A': 3},
    );

    final edited = catalog.productById('prd_1')!;
    expect(edited.sizes, isEmpty);
    // Product.toRemoteMap() is what SyncService pushes to Firestore:
    // an empty list also overwrites the legacy `sizes` on every other
    // phone, instead of re-sending the old labels.
    expect(edited.toRemoteMap()['sizes'], isEmpty);
    expect(edited.toRemoteMap()['variants'], ['A']);
  });

  test('editing again after the clear shows only the new variants', () async {
    await LocalDb.I.upsertProduct(legacyProduct());

    final catalog = CatalogProvider();
    await catalog.reload();
    final p = catalog.productById('prd_1')!;
    await catalog.updateProduct(
      product: p,
      name: 'Kurta',
      rate: 120,
      subcategoryId: 'sub_1',
      variants: ['A'],
      variantQty: const {'A': 1},
    );

    // The edit screen seeds its variant rows from [...sizes, ...variants];
    // with sizes cleared, a reopened editor shows exactly the new label.
    final reopened = catalog.productById('prd_1')!;
    expect([...reopened.sizes, ...reopened.variants], ['A']);
  });
}
