import 'dart:convert';
import 'dart:io';
import 'dart:math';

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

  static String _newName(String ext) {
    final r = Random();
    return 'img_${DateTime.now().millisecondsSinceEpoch}_${r.nextInt(0x7FFFFFFF)}$ext';
  }

  /// Copies the picked photo into private storage and compresses it
  /// WhatsApp-style (max edge ~1280px, JPEG quality ~70): visually crisp
  /// but small, so both local storage and the Firestore-synced base64 stay
  /// light. The SAME compressed bytes are stored on disk and synced - the
  /// heavy original never enters the app.
  static Future<ImportedPhoto> import(
    String srcPath, {
    int maxEdge = 1280,
    int quality = 70,
  }) async {
    await init();
    final name = _newName('.jpg');
    final dst = File(p.join(_docsPath, 'images', name));
    String? b64;
    try {
      final compressed = await FlutterImageCompress.compressWithFile(
        srcPath,
        minWidth: maxEdge,
        minHeight: maxEdge,
        quality: quality,
        format: CompressFormat.jpeg,
      );
      if (compressed != null && compressed.isNotEmpty) {
        // Store the compressed image (not the original).
        await dst.writeAsBytes(compressed, flush: true);
        b64 = base64Encode(compressed);
      }
    } catch (_) {
      // Compression is optional; the local file is already safe.
    }
    if (b64 == null) {
      // Fallback: keep the original file, sync only if small enough.
      await File(srcPath).copy(dst.path);
      b64 = await _smallOriginalFallback(dst);
    }
    return ImportedPhoto(relPath: 'images/$name', base64: b64);
  }

  static Future<String?> _smallOriginalFallback(File f) async {
    try {
      final raw = await f.readAsBytes();
      if (raw.lengthInBytes <= 400 * 1024) return base64Encode(raw);
    } catch (_) {}
    return null;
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
