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

  /// Copies the picked photo into private storage and also produces a
  /// downscaled JPEG (base64) that can be synced through Firestore so the
  /// same vendor account sees photos on every device.
  static Future<ImportedPhoto> import(
    String srcPath, {
    int maxEdge = 900,
    int quality = 72,
  }) async {
    await init();
    final ext = p.extension(srcPath).toLowerCase();
    final name = _newName(ext.isEmpty || ext.length > 5 ? '.jpg' : ext);
    final dst = File(p.join(_docsPath, 'images', name));
    await File(srcPath).copy(dst.path);

    String? b64;
    try {
      final compressed = await FlutterImageCompress.compressWithFile(
        dst.path,
        minWidth: maxEdge,
        minHeight: maxEdge,
        quality: quality,
        format: CompressFormat.jpeg,
      );
      if (compressed != null && compressed.isNotEmpty) {
        b64 = base64Encode(compressed);
      }
    } catch (_) {
      // Compression is optional; the local file is already safe.
    }
    b64 ??= await _smallOriginalFallback(dst);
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
}
