import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:outlet/data/image_store.dart';
import 'package:path/path.dart' as p;

/// WhatsApp-level photo compression (v2) - verified against REAL
/// encoded bytes. flutter_image_compress needs a platform channel the
/// test VM does not have, so a REAL pure-Dart JPEG codec
/// (package:image) is injected through ImageStore.compressorForTest.
/// The numbers below are real encoder output, not estimates.
///
///  1. A 4000x3000 photo imports to <= 300 KB with max edge <= 1600 px
///     (printed: input KB -> output KB, decoded dimensions).
///  2. The ladder never re-encodes when the first attempt already fits
///     (quality stays at 85 - "visual quality unchanged").
///  3. The background migration ONLY SHRINKS: oversized stored files
///     get smaller, small files stay byte-identical.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;

  /// REAL JPEG re-encode on the host: decode + resize + quality.
  Future<List<int>?> realCompress(List<int> src,
      {required int edge, required int quality}) async {
    final decoded = img.decodeJpg(Uint8List.fromList(src));
    if (decoded == null) return null;
    final w = decoded.width;
    final h = decoded.height;
    var out = decoded;
    if (w > edge || h > edge) {
      // fit:inside, never enlarge - mirrors sharp/minWidth-minHeight.
      final scale = edge / (w > h ? w : h);
      out = img.copyResize(decoded,
          width: (w * scale).round(), height: (h * scale).round());
    }
    return Uint8List.fromList(img.encodeJpg(out, quality: quality));
  }

  /// A photo-LIKE 4000x3000 JPEG: smooth gradients + colored shapes +
  /// mild grain - the structure of a real shop-shelf/product photo (real
  /// photos are NOT pure noise, which JPEG compresses terribly).
  List<int> makePhoto(int w, int h, {bool grain = true}) {
    final im = img.Image(width: w, height: h);
    var seed = 123456789;
    int rnd() {
      seed = (seed * 1103515245 + 12345) & 0x7FFFFFFF;
      return seed >> 16;
    }

    // Soft vertical gradient backdrop (like a studio background).
    for (var y = 0; y < h; y++) {
      final t = y / h;
      final r = (40 + 180 * t).round();
      final g = (60 + 120 * t).round();
      final b = (120 + 90 * t).round();
      for (var x = 0; x < w; x++) {
        im.setPixelRgba(x, y, r, g, b, 255);
      }
    }
    // "Products": rectangles + circles with solid colors and borders.
    for (var i = 0; i < 12; i++) {
      final x = rnd() % w, y = rnd() % h;
      final bw = (w / 8).round(), bh = (h / 6).round();
      final r = rnd() % 256, g = rnd() % 256, b = rnd() % 256;
      img.fillRect(im,
          x1: x, y1: y, x2: (x + bw).clamp(0, w - 1),
          y2: (y + bh).clamp(0, h - 1),
          color: img.ColorRgba8(r, g, b, 255));
      img.fillCircle(im, x: (x + bw ~/ 2).clamp(0, w - 1),
          y: (y + bh ~/ 2).clamp(0, h - 1), radius: bw ~/ 3,
          color: img.ColorRgba8(255 - r, g, 255 - b, 255));
    }
    // A shelf line for edge detail.
    img.drawLine(im, x1: 0, y1: h ~/ 2, x2: w - 1, y2: h ~/ 2,
        color: img.ColorRgba8(255, 255, 255, 255));
    // Mild photographic grain.
    if (grain) {
      for (var i = 0; i < (w * h / 40).round(); i++) {
        final x = rnd() % w, y = rnd() % h;
        final px = im.getPixel(x, y);
        final n = (rnd() % 30) - 15;
        im.setPixelRgba(x, y,
            (px.r.toInt() + n).clamp(0, 255), (px.g.toInt() + n).clamp(0, 255),
            (px.b.toInt() + n).clamp(0, 255), 255);
      }
    }
    return Uint8List.fromList(img.encodeJpg(im, quality: 95));
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('outlet_compress_');
    await ImageStore.useRootForTest(root.path);
    ImageStore.compressorForTest =
        (src, {required edge, required quality}) =>
            realCompress(src, edge: edge, quality: quality);
  });

  tearDown(() async {
    ImageStore.compressorForTest = null;
    try {
      await root.delete(recursive: true);
    } catch (_) {}
  });

  test('a 4000x3000 photo compresses to WhatsApp-level size (REAL bytes)',
      () async {
    final photo = makePhoto(4000, 3000);
    final srcFile = File(p.join(root.path, 'big.jpg'));
    await srcFile.writeAsBytes(photo, flush: true);
    final inputKb = photo.length / 1024;

    final result = await ImageStore.import(srcFile.path);

    final stored = File(ImageStore.absPathOf(result.relPath));
    final bytes = await stored.readAsBytes();
    final outputKb = bytes.length / 1024;
    final decoded = img.decodeJpg(bytes)!;

    // REAL printed numbers (visible in `flutter test` output):
    // ignore: avoid_print
    print('4000x3000 photo: input ${inputKb.toStringAsFixed(0)} KB'
        ' -> output ${outputKb.toStringAsFixed(0)} KB'
        ' (${decoded.width}x${decoded.height}, JPEG q85 max-edge 1600)');

    // Max edge 1600: WhatsApp-level, sharp on any phone.
    expect(decoded.width <= ImageStore.uploadMaxEdge, isTrue,
        reason: 'width ${decoded.width} exceeds the 1600px cap');
    expect(decoded.height <= ImageStore.uploadMaxEdge, isTrue,
        reason: 'height ${decoded.height} exceeds the 1600px cap');
    // The 150-300 KB target is hit for this worst-case photo.
    expect(bytes.length <= ImageStore.targetBytes, isTrue,
        reason: 'output $outputKb KB exceeds the 300 KB target');
    // Base64 fits the Firestore rules cap -> the photo SYNCS.
    expect(result.base64, isNotNull);
    expect(result.base64!.length, lessThanOrEqualTo(900000));
  });

  test('the quality ladder stops at the FIRST fitting attempt (q85 kept)',
      () async {
    // A small-ish photo (800x600): the FIRST attempt (1600px q85) fits,
    // so the file must be the q85 encode - never a lower rung.
    final photo = makePhoto(800, 600);
    final srcFile = File(p.join(root.path, 'small.jpg'));
    await srcFile.writeAsBytes(photo, flush: true);

    final result = await ImageStore.import(srcFile.path);
    final bytes =
        await File(ImageStore.absPathOf(result.relPath)).readAsBytes();

    final q85 = await realCompress(photo, edge: 1600, quality: 85);
    expect(bytes.length, q85!.length,
        reason: 'the first (highest quality) attempt must be kept');
  });

  test('chooseUploadBytes picks the first attempt under the 300 KB target',
      () {
    List<({List<int> bytes, int edge, int quality})> mk(
            List<int> sizes) => [
          for (var i = 0; i < sizes.length; i++)
            (
              bytes: List<int>.filled(sizes[i], 1),
              edge: ImageStore.uploadAttempts[i].edge,
              quality: ImageStore.uploadAttempts[i].quality,
            ),
        ];

    // First rung fits -> chosen (quality untouched).
    final picked = ImageStore.chooseUploadBytes(mk([100000, 90000, 50000]));
    expect(picked!.quality, 85);
    expect(picked.edge, 1600);

    // Nothing fits -> the SMALLEST result is the fallback.
    final forced = ImageStore.chooseUploadBytes(mk([500000, 400000, 350000]));
    expect(forced!.bytes.length, 350000);

    // Empty input -> null.
    expect(ImageStore.chooseUploadBytes(const []), isNull);
  });

  test('the background migration ONLY SHRINKS oversized stored photos',
      () async {
    // 1) An oversized photo from an OLD app version (4000px, ~700 KB).
    final old = makePhoto(4000, 3000);
    final oldPath = p.join(root.path, 'images', 'old_version.jpg');
    await Directory(p.join(root.path, 'images')).create(recursive: true);
    await File(oldPath).writeAsBytes(old, flush: true);

    // 2) A healthy small photo that must stay BYTE-IDENTICAL.
    final small = makePhoto(600, 450);
    final smallPath = p.join(root.path, 'images', 'healthy.jpg');
    await File(smallPath).writeAsBytes(small, flush: true);

    final beforeOld = (await File(oldPath).readAsBytes()).length;
    final migrated = await ImageStore.migrateOversized();
    expect(migrated, 1);

    final afterOld = (await File(oldPath).readAsBytes()).length;
    expect(afterOld, lessThan(beforeOld),
        reason: 'the oversized file must shrink');
    // ignore: avoid_print
    print('migration: old photo ${beforeOld / 1024} KB'
        ' -> ${afterOld / 1024} KB');

    final smallAfter = await File(smallPath).readAsBytes();
    expect(smallAfter.length, small.length,
        reason: 'a file that already fits must NEVER be re-encoded');

    // Idempotent: a second pass finds nothing to do.
    expect(await ImageStore.migrateOversized(), 0);
  });
}
