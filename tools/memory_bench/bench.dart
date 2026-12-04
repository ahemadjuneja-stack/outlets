// Memory benchmark: 1000 products with realistic ~80 KB base64 photos.
//
// Run each mode as a SEPARATE process so heap state cannot leak between
// measurements:
//   dart run bench.dart --seed /tmp/outlet-bench-products.db
//   dart run bench.dart --old /tmp/outlet-bench-products.db
//   dart run bench.dart --new /tmp/outlet-bench-products.db
//
// --old = the previous list query (SELECT *, including photo_base64)
// --new = the current lean query (photo_base64 column omitted)
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:sqlite3/open.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const int kCount = 1000;

// Same columns as lib/data/local_db.dart _productCols.
const List<String> kLeanColumns = [
  'id',
  'subcategory_id',
  'name',
  'rate',
  'sizes',
  'variants',
  'variant_qty',
  'stockout_variants',
  'photo_path',
  'stock_out',
  'deleted',
  'dirty',
  'updated_at',
];

void ffiInit() {
  open.overrideFor(OperatingSystem.linux, () {
    for (final path in [
      '/usr/lib/aarch64-linux-gnu/libsqlite3.so.0',
      '/usr/lib/x86_64-linux-gnu/libsqlite3.so.0',
      'libsqlite3.so.0',
    ]) {
      try {
        return DynamicLibrary.open(path);
      } catch (_) {}
    }
    return DynamicLibrary.open('libsqlite3.so');
  });
}

class ProductLike {
  final String id;
  final String name;
  final String? photoPath;
  final String? photoBase64;
  ProductLike(this.id, this.name, this.photoPath, this.photoBase64);
  int get photoChars => photoBase64?.length ?? 0;
}

// Kept at top level so the rows cannot be GC'd before RSS is measured.
List<ProductLike>? keepRows;

Uint8List pseudoBytes(int length, int seed) {
  final out = Uint8List(length);
  var x = (0x9e3779b9 ^ seed) & 0xffffffff;
  for (var i = 0; i < length; i++) {
    x ^= x << 13;
    x ^= x >>> 17;
    x ^= x << 5;
    x &= 0xffffffff;
    out[i] = x & 0xff;
  }
  return out;
}

int peakRssBytes() {
  try {
    final text = File('/proc/self/status').readAsStringSync();
    final m = RegExp(r'^VmHWM:\s+(\d+) kB', multiLine: true).firstMatch(text);
    if (m != null) return int.parse(m.group(1)!) * 1024;
  } catch (_) {}
  return -1;
}

Future<void> main(List<String> args) async {
  final dbPath = args.last;
  final seed = args.contains('--seed');
  final full = args.contains('--old');
  final lean = args.contains('--new');
  if (!seed && full == lean) {
    throw ArgumentError('pass exactly one of --seed, --old, --new');
  }

  final factory = createDatabaseFactoryFfi(ffiInit: ffiInit, noIsolate: true);
  final db = await factory.openDatabase(dbPath);
  try {
    if (seed) {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS products (
          id TEXT PRIMARY KEY, subcategory_id TEXT, name TEXT, rate REAL,
          sizes TEXT, variants TEXT, variant_qty TEXT, stockout_variants TEXT,
          photo_path TEXT, photo_base64 TEXT, stock_out INTEGER, deleted INTEGER,
          dirty INTEGER, updated_at INTEGER)
      ''');
      await db.delete('products');
      for (var start = 0; start < kCount; start += 50) {
        final batch = db.batch();
        for (var i = start; i < start + 50 && i < kCount; i++) {
          batch.insert('products', {
            'id': 'p-$i',
            'subcategory_id': 'sub-${i % 12}',
            'name': 'Product $i',
            'rate': 100 + i * 0.5,
            'sizes': '["S","M","L"]',
            'variants': '["Red","Blue"]',
            'variant_qty': '{"Red":1,"Blue":1}',
            'stockout_variants': '[]',
            'photo_path': 'photos/p-$i.jpg',
            'photo_base64': base64.encode(pseudoBytes(60000 + (i % 20000), i)),
            'stock_out': 0,
            'deleted': 0,
            'dirty': 0,
            'updated_at': 1700000000000 - i,
          });
        }
        await batch.commit(noResult: true);
      }
      stdout.writeln(jsonEncode({'seeded': kCount, 'db': dbPath}));
      return;
    }

    final rows = await db.query(
      'products',
      columns: full ? null : kLeanColumns,
      where: 'deleted = 0',
      orderBy: 'updated_at DESC',
    );
    keepRows = rows
        .map((m) => ProductLike(
              m['id'] as String,
              m['name'] as String,
              m['photo_path'] as String?,
              m['photo_base64'] as String?,
            ))
        .toList();
    stdout.writeln(jsonEncode({
      'mode': full ? 'old-full-rows' : 'new-lean-rows',
      'products': keepRows!.length,
      'photo_base64_chars':
          keepRows!.fold<int>(0, (sum, p) => sum + p.photoChars),
      'current_rss_bytes': ProcessInfo.currentRss,
      'peak_rss_bytes': peakRssBytes(),
      'checksum': keepRows!.first.name.length + keepRows!.last.id.length,
    }));
  } finally {
    await db.close();
  }
}
