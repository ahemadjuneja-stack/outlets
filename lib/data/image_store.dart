import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class ImportedPhoto {
  final String relPath;
  final String? base64;
  ImportedPhoto({required this.relPath, this.base64});
}

/// Keeps every catalog photo inside the app's PRIVATE internal storage
/// (getApplicationDocumentsDirectory). Deleting a photo from the phone
/// gallery can never delete it from OUTLET. An OTA app update also keeps
/// this directory intact, so images survive in-app updates.
class ImageStore {
  ImageStore._();

  static late String _docsPath;
  static bool _ready = false;

  static Future<void> init() async {
    if (_ready) return;
    final docs = await getApplicationDocumentsDirectory();
    _docsPath = docs.path;
    final images = Directory(p.join(_docsPath, 'images'));
    if (!await images.exists()) {
      await images.create(recursive: true);
    }
    _ready = true;
  }

  /// Absolute path for a stored relative path like 'images/img_xxx.jpg'.
  /// Defensive: if init() has not run yet, returns the path unchanged
  /// (the existsSync check in the UI then simply falls back to base64).
  static String absPathOf(String relPath) {
    if (!_ready || p.isAbsolute(relPath)) return relPath;
    return p.join(_docsPath, relPath);
  }

  /// Tests / tools only: use this directory as the storage root instead
  /// of the platform documents directory, so unit tests never touch
  /// path-provider (which has no platform channel on the host).
  static Future<void> useRootForTest(String rootPath) async {
    _docsPath = rootPath;
    final images = Directory(p.join(_docsPath, 'images'));
    if (!await images.exists()) {
      await images.create(recursive: true);
    }
    _ready = true;
  }

  static String _newName(String ext) {
    final r = Random();
    return 'img_${DateTime.now().millisecondsSinceEpoch}_${r.nextInt(0x7FFFFFFF)}$ext';
  }

  /// Copies the picked photo into private storage and compresses it
  /// WhatsApp-level (v2): max edge ~1600px, JPEG quality ~85, aiming for
  /// 150-300 KB. Visually unchanged on phones - modern sensors produce
  /// 4000px+ photos that nobody can zoom on a 6-inch screen anyway.
  /// The SAME compressed bytes are stored on disk and synced - the heavy
  /// original never enters the app.
  /// Hard cap enforced by firestore.rules photoOk(). Anything longer is
  /// rejected by the server, so it must never leave this device.
  static const int maxSyncedBase64 = 900000;

  /// v2 compression targets (WhatsApp-level, quality-first).
  static const int uploadMaxEdge = 1600;
  static const int uploadQuality = 85;
  static const int targetBytes = 300 * 1024; // aim <= 300 KB

  /// Test-only compression hook. Null in production (the real
  /// flutter_image_compress platform plugin is used). A test injects a
  /// REAL pure-Dart JPEG codec here so the WhatsApp-level size targets
  /// are verified against actual encoded bytes on the host VM.
  static Future<List<int>?> Function(List<int> src,
      {required int edge, required int quality})? compressorForTest;

  static Future<List<int>?> _compress(List<int> src, int edge, int quality) async {
    final hook = compressorForTest;
    if (hook != null) {
      return hook(src, edge: edge, quality: quality);
    }
    try {
      return await FlutterImageCompress.compressWithList(
        Uint8List.fromList(src),
        minWidth: edge,
        minHeight: edge,
        quality: quality,
        format: CompressFormat.jpeg,
      );
    } catch (_) {
      return null;
    }
  }

  /// The (edge, quality) ladder. Starts at WhatsApp-level and steps down
  /// ONLY while the output is still too big - most photos stop after the
  /// first attempt, so quality stays untouched.
  static const List<({int edge, int quality})> uploadAttempts = [
    (edge: 1600, quality: 85),
    (edge: 1600, quality: 80),
    (edge: 1280, quality: 80),
    (edge: 1024, quality: 78),
    (edge: 800, quality: 75),
    (edge: 640, quality: 70),
  ];

  /// Picks the first attempt whose output fits [targetBytes]; keeps the
  /// smallest result as the fallback when even the smallest attempt is
  /// too big. Pure and synchronous so tests can verify the DECISION
  /// logic with real bytes.
  static ({List<int> bytes, int edge, int quality})? chooseUploadBytes(
    List<({List<int> bytes, int edge, int quality})> results,
  ) {
    if (results.isEmpty) return null;
    var smallest = results.first;
    for (final r in results) {
      if (r.bytes.length <= targetBytes) return r; // first one that fits
      if (r.bytes.length < smallest.bytes.length) smallest = r;
    }
    return smallest; // none fit - use the smallest we produced
  }

  static Future<ImportedPhoto> import(
    String srcPath, {
    int maxEdge = uploadMaxEdge,
    int quality = uploadQuality,
  }) async {
    await init();
    final name = _newName('.jpg');
    final dst = File(p.join(_docsPath, 'images', name));

    // Compress progressively harder until the bytes fit the ~300 KB
    // target. The local file always keeps the photo; only the SYNCED
    // copy is rejected (base64 = null) when even the smallest attempt is
    // too big - one huge photo must never block the whole catalog.
    List<int>? bestBytes;
    String? bestB64;
    List<int>? srcBytes;
    for (final a in uploadAttempts) {
      // Respect explicit caller limits (thumbnails pass smaller edges).
      final edge = a.edge < maxEdge ? a.edge : maxEdge;
      final q = a.quality < quality ? a.quality : quality;
      try {
        final bytes = compressorForTest != null
            ? await _compress(
                srcBytes ??= await File(srcPath).readAsBytes(), edge, q)
            : await FlutterImageCompress.compressWithFile(
                srcPath,
                minWidth: edge,
                minHeight: edge,
                quality: q,
                format: CompressFormat.jpeg,
              );
        if (bytes == null || bytes.isEmpty) continue;
        final b64 = base64Encode(bytes);
        final fits = b64.length <= maxSyncedBase64;
        if (bytes.length <= targetBytes && fits) {
          bestBytes = bytes;
          bestB64 = b64;
          break;
        }
        if (bestBytes == null || bytes.length < bestBytes.length) {
          bestBytes = bytes;
          bestB64 = b64;
        }
      } catch (_) {
        // Compression is optional; the local file is already safe.
      }
    }

    if (bestBytes != null) {
      await dst.writeAsBytes(bestBytes, flush: true);
      return ImportedPhoto(
        relPath: 'images/$name',
        // Too big to sync: keep it local-only instead of sending a write
        // Firestore will certainly reject.
        base64: (bestB64?.length ?? 0) <= maxSyncedBase64 ? bestB64 : null,
      );
    }

    // Fallback: keep the original file, sync only if small enough.
    await File(srcPath).copy(dst.path);
    return ImportedPhoto(
      relPath: 'images/$name',
      base64: await _smallOriginalFallback(dst),
    );
  }

  /// Background migration for photos imported by OLDER versions of the
  /// app (1280px/q70 era or bigger): any stored image larger than the
  /// current WhatsApp-level limits is re-compressed ONCE, in place.
  /// ONLY SHRINKS - never touches a file that already fits (edge and
  /// size), so re-running is idempotent and quality is never re-JPEGed
  /// needlessly. Best-effort: one bad file never stops the sweep.
  static bool _migrating = false;

  static Future<int> migrateOversized() async {
    if (_migrating) return 0;
    _migrating = true;
    var migrated = 0;
    try {
      await init();
      final dir = Directory(p.join(_docsPath, 'images'));
      if (!await dir.exists()) return 0;
      await for (final entity in dir.list()) {
        if (entity is! File) continue;
        try {
          final bytes = await entity.readAsBytes();
          if (bytes.lengthInBytes <= targetBytes) continue; // already small
          final decoded = await _compress(bytes, uploadMaxEdge, uploadQuality);
          // Only overwrite when it actually got smaller AND still looks
          // right (decoded non-empty). A failed decode leaves the file.
          if (decoded != null &&
              decoded.isNotEmpty &&
              decoded.length < bytes.lengthInBytes) {
            await entity.writeAsBytes(decoded, flush: true);
            migrated++;
          }
        } catch (_) {
          // Skip this file; the next sweep can retry.
        }
      }
    } catch (_) {
      // The whole sweep is best-effort.
    } finally {
      _migrating = false;
    }
    return migrated;
  }

  static Future<String?> _smallOriginalFallback(File f) async {
    try {
      final raw = await f.readAsBytes();
      if (raw.lengthInBytes <= 400 * 1024) return base64Encode(raw);
    } catch (_) {}
    return null;
  }

  /// Base64 of a stored photo FILE, used only when pushing to Firestore.
  /// The DB's `photo_base64` column is the fallback for rows that came
  /// from another device; on-device photos always come from the file.
  static Future<String?> base64OfRel(String? rel) async {
    if (rel == null || rel.isEmpty) return null;
    try {
      final bytes = await File(absPathOf(rel)).readAsBytes();
      // 675000 bytes -> base64 <= 900000 chars (firestore.rules cap).
      if (bytes.isEmpty || bytes.length > 675000) return null;
      return base64Encode(bytes);
    } catch (_) {
      return null;
    }
  }

  /// Writes a synced base64 photo into private storage and returns the
  /// relative path. Used when pulling catalog data from other devices.
  static Future<String?> saveFromBase64(String? b64) async {
    if (b64 == null || b64.isEmpty) return null;
    await init();
    try {
      final bytes = base64Decode(b64);
      final name = 'sync_${_newName('.jpg')}';
      final f = File(p.join(_docsPath, 'images', name));
      await f.writeAsBytes(bytes, flush: true);
      return 'images/$name';
    } catch (_) {
      return null;
    }
  }

  /// Private COPY of an already-stored photo file (new name, new bytes on
  /// disk). Cart and order line items must own their photo file: the
  /// product's file can be replaced by a remote update or cleaned up with
  /// a tombstone purge, and the order history must survive all of that.
  /// Returns the new relative path, or null when the source is missing.
  static Future<String?> copyRel(String? rel) async {
    if (rel == null || rel.isEmpty) return null;
    await init();
    try {
      final src = File(absPathOf(rel));
      if (!await src.exists()) return null;
      final name = 'item_${_newName('.jpg')}';
      final dst = File(p.join(_docsPath, 'images', name));
      await src.copy(dst.path);
      return 'images/$name';
    } catch (_) {
      return null;
    }
  }

  static Future<void> deleteRel(String? rel) async {
    if (rel == null || rel.isEmpty) return;
    try {
      final f = File(absPathOf(rel));
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  /// Removes every stored photo (used when a DIFFERENT vendor signs in on
  /// this phone - cached photos must never leak across accounts).
  static Future<void> clearAll() async {
    try {
      await init();
      final dir = Directory(p.join(_docsPath, 'images'));
      if (!await dir.exists()) return;
      await for (final f in dir.list()) {
        if (f is File) {
          try {
            await f.delete();
          } catch (_) {}
        }
      }
    } catch (_) {}
  }
}
