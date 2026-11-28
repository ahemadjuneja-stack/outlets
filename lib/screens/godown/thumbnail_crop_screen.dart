import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../app_theme.dart';
import '../../widgets/common.dart' show thumbAspectLabel;

/// Interactive, photo-editor style thumbnail cropper.
///
/// After picking ANY photo the user lands here: the photo is shown
/// auto-center-cropped into the required frame (16:9 for categories,
/// 1:1 for subcategories). The user can drag it up/down/sideways,
/// pinch to zoom OR use the zoom slider to fine-tune exactly which
/// part stays visible. The crop frame's aspect ratio is LOCKED, so the
/// saved image always matches the thumbnail shape used everywhere.
/// Save writes a cropped JPEG to a temp file and pops with its path.
class ThumbnailCropScreen extends StatefulWidget {
  final String sourcePath;
  /// Target ratio width/height (1.0 = square, 16/9 = wide).
  final double aspect;
  final String title;

  const ThumbnailCropScreen({
    super.key,
    required this.sourcePath,
    required this.aspect,
    required this.title,
  });

  @override
  State<ThumbnailCropScreen> createState() => _ThumbnailCropScreenState();
}

class _ThumbnailCropScreenState extends State<ThumbnailCropScreen> {
  final TransformationController _ctrl = TransformationController();
  ui.Image? _img;
  String? _error;
  bool _saving = false;
  double _frameW = 0;
  double _frameH = 0;

  @override
  void initState() {
    super.initState();
    _loadImage();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _loadImage() async {
    try {
      final bytes = await File(widget.sourcePath).readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      if (mounted) setState(() => _img = frame.image);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Could not read this image. Pick another one.');
      }
    }
  }

  /// Keep the transformation matrix inside "image always covers the
  /// frame" bounds: translation must stay within
  ///   tx in [W(1-s), 0]  and  ty in [H(1-s), 0]
  /// so no black gaps can remain after the gesture ends.
  void _clampMatrix() {
    final m = _ctrl.value;
    final s = m.storage[0];
    if (s <= 0 || _frameW <= 0 || _frameH <= 0) return;
    double tx = m.storage[12];
    double ty = m.storage[13];
    final minX = _frameW * (1 - s);
    final minY = _frameH * (1 - s);
    if (tx < minX) tx = minX;
    if (tx > 0) tx = 0;
    if (ty < minY) ty = minY;
    if (ty > 0) ty = 0;
    _ctrl.value = Matrix4.identity()
      ..setEntry(0, 0, s)
      ..setEntry(1, 1, s)
      ..setEntry(0, 3, tx)
      ..setEntry(1, 3, ty);
  }

  /// Current zoom scale of the crop frame.
  double get _scale {
    final s = _ctrl.value.storage[0];
    return s > 0 ? s : 1.0;
  }

  /// Sets the zoom to exactly [s] (used by the zoom slider), keeping the
  /// CENTER of the visible area fixed and clamping so no gaps can appear.
  void _setScale(double s) {
    if (_frameW <= 0 || _frameH <= 0) return;
    final m = _ctrl.value;
    final old = _scale;
    // Center of the visible region in child coordinates.
    final cx = (_frameW / 2 - m.storage[12]) / old;
    final cy = (_frameH / 2 - m.storage[13]) / old;
    var tx = _frameW / 2 - cx * s;
    var ty = _frameH / 2 - cy * s;
    // Clamp inside the cover bounds.
    tx = tx.clamp(_frameW * (1 - s), 0.0);
    ty = ty.clamp(_frameH * (1 - s), 0.0);
    _ctrl.value = Matrix4.identity()
      ..setEntry(0, 0, s)
      ..setEntry(1, 1, s)
      ..setEntry(0, 3, tx)
      ..setEntry(1, 3, ty);
  }

  Future<void> _save() async {
    final img = _img;
    if (img == null || _saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final iw = img.width.toDouble();
      final ih = img.height.toDouble();
      // Cover-fit math of the frame child at identity transformation.
      final cs = (_frameW / iw) > (_frameH / ih) ? _frameW / iw : _frameH / ih;
      final offX = (_frameW - iw * cs) / 2;
      final offY = (_frameH - ih * cs) / 2;
      // Visible region in child (frame) coordinates, then in image pixels.
      final m = _ctrl.value;
      final s = m.storage[0] > 0 ? m.storage[0] : 1.0;
      final tx = m.storage[12];
      final ty = m.storage[13];
      double cx0 = -tx / s;
      double cy0 = -ty / s;
      double cw = _frameW / s;
      double ch = _frameH / s;
      double sx = (cx0 - offX) / cs;
      double sy = (cy0 - offY) / cs;
      double sw = cw / cs;
      double sh = ch / cs;
      // Clamp to the image bounds.
      if (sx < 0) {
        sw += sx;
        sx = 0;
      }
      if (sy < 0) {
        sh += sy;
        sy = 0;
      }
      if (sx + sw > iw) sw = iw - sx;
      if (sy + sh > ih) sh = ih - sy;
      if (sw < 1 || sh < 1) throw StateError('crop too small');

      // Output size: exact target aspect, capped at 960px wide (crisp,
      // but small enough for fast sync).
      final ratio = widget.aspect;
      var outW = 960;
      var outH = (outW / ratio).round();
      if (sw < outW) {
        outW = sw.round();
        outH = (outW / ratio).round();
      }
      if (outW < 1 || outH < 1) throw StateError('output too small');

      // Render the crop to a new image.
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      final paint = ui.Paint()
        ..filterQuality = ui.FilterQuality.high
        ..isAntiAlias = true;
      canvas.drawImageRect(
        img,
        ui.Rect.fromLTWH(sx, sy, sw, sh),
        ui.Rect.fromLTWH(0, 0, outW.toDouble(), outH.toDouble()),
        paint,
      );
      final picture = recorder.endRecording();
      final rendered = await picture.toImage(outW, outH);
      final data = await rendered.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) throw StateError('render failed');
      Uint8List bytes = data.buffer.asUint8List();

      // Compress to a light JPEG (same pipeline as other photos).
      try {
        final jpg = await FlutterImageCompress.compressWithList(
          bytes,
          minWidth: outW,
          minHeight: outH,
          quality: 80,
          format: CompressFormat.jpeg,
        );
        if (jpg.isNotEmpty) bytes = jpg;
      } catch (_) {
        // Keep the PNG if compression is unavailable.
      }

      final tmp = await getTemporaryDirectory();
      final out = p.join(tmp.path,
          'crop_${DateTime.now().millisecondsSinceEpoch}.jpg');
      await File(out).writeAsBytes(bytes, flush: true);
      if (mounted) Navigator.of(context).pop(out);
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = 'Crop failed, please try again.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        // WhatsApp-DP style: Cancel lives top-left as a plain close
        // button; the one action that matters (Save) is a BIG always
        // visible button at the bottom.
        leading: IconButton(
          tooltip: 'Cancel',
          icon: const Icon(Icons.close),
          onPressed: _saving ? null : () => Navigator.of(context).pop(null),
        ),
      ),
      body: _error != null && _img == null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(26),
                child: Text(_error!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: AppColors.danger)),
              ),
            )
          : _img == null
              ? const Center(child: CircularProgressIndicator())
              : Column(
                  children: [
                    Expanded(
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.all(18),
                          child: LayoutBuilder(
                            builder: (context, cons) {
                              var fw = cons.maxWidth;
                              var fh = fw / widget.aspect;
                              if (fh > cons.maxHeight) {
                                fh = cons.maxHeight;
                                fw = fh * widget.aspect;
                              }
                              _frameW = fw;
                              _frameH = fh;
                              return SizedBox(
                                width: fw,
                                height: fh,
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(16),
                                  child: InteractiveViewer(
                                    transformationController: _ctrl,
                                    minScale: 1.0,
                                    maxScale: 4.0,
                                    boundaryMargin:
                                        const EdgeInsets.all(double.infinity),
                                    onInteractionEnd: (_) => _clampMatrix(),
                                    child: Image.file(
                                      File(widget.sourcePath),
                                      fit: BoxFit.cover,
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                    if (_error != null)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: Text(_error!,
                            style: const TextStyle(color: AppColors.danger)),
                      ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 6, 20, 10),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.pan_tool_alt_outlined,
                              size: 18, color: AppColors.textDim),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              'Drag the photo to adjust, pinch or use the slider '
                              'to zoom - the frame stays locked at '
                              '${thumbAspectLabel(widget.aspect)}',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                  fontSize: 13.5, color: AppColors.textDim),
                            ),
                          ),
                        ],
                      ),
                    ),
                    // Zoom SLIDER: same precision as a photo editor - pinch
                    // works too, and the slider tracks the pinch live.
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      child: AnimatedBuilder(
                        animation: _ctrl,
                        builder: (context, _) => Row(
                          children: [
                            const Icon(Icons.zoom_out,
                                size: 21, color: AppColors.textDim),
                            Expanded(
                              child: Slider(
                                value: _scale.clamp(1.0, 4.0),
                                min: 1.0,
                                max: 4.0,
                                onChanged: _saving ? null : _setScale,
                              ),
                            ),
                            const Icon(Icons.zoom_in,
                                size: 21, color: AppColors.textDim),
                            const SizedBox(width: 6),
                            // Reset: back to the centered 1x auto-crop.
                            IconButton(
                              tooltip: 'Reset',
                              icon: const Icon(Icons.restart_alt, size: 22),
                              color: AppColors.textDim,
                              onPressed: _saving ? null : () => _setScale(1.0),
                            ),
                          ],
                        ),
                      ),
                    ),
                    // BIG, impossible-to-miss Save button - the old AppBar
                    // action was easy to miss (and clipped on some phones).
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                      child: SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(58),
                            textStyle: const TextStyle(
                                fontSize: 18.5, fontWeight: FontWeight.w800),
                          ),
                          onPressed: (_img == null || _saving) ? null : _save,
                          icon: _saving
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(strokeWidth: 2.4),
                                )
                              : const Icon(Icons.check_rounded, size: 26),
                          label: Text(_saving ? 'Saving...' : 'Save'),
                        ),
                      ),
                    ),
                  ],
                ),
    );
  }
}
