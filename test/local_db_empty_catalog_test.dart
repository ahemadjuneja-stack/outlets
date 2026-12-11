import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:outlet/data/image_store.dart';
import 'package:outlet/data/local_db.dart';

/// Sync self-heal support: a local catalog with no live rows is what an
/// app update / DB repair / storage cleanup leaves behind. SyncService
/// uses this check to force ONE full re-pull instead of leaving the
/// vendor on an empty catalog forever.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late String dbPath;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('outlet-empty-catalog-');
    dbPath = '${dir.path}/outlet_test.db';
    // ImageStore.init() (called by LocalDb._open) resolves its root via
    // path_provider, which has no implementation in unit tests.
    await ImageStore.useRootForTest('${dir.path}/images');
    await LocalDb.I.useDatabaseFileForTest(dbPath);
  });

  tearDown(() async {
    await LocalDb.I.resetForTest();
    await databaseFactory.deleteDatabase(dbPath);
    await dir.delete(recursive: true);
  });

  test('isCatalogEmpty is true only while no live catalog rows exist',
      () async {
    expect(await LocalDb.I.isCatalogEmpty(), isTrue);

    await LocalDb.I.upsertCategoryRemote({
      'id': 'cat_1',
      'name': 'Shirts',
      'photo_path': null,
      'photo_base64': null,
      'sort_index': 0,
      'deleted': 0,
      'updated_at': 1,
    });
    expect(await LocalDb.I.isCatalogEmpty(), isFalse);
  });
}
