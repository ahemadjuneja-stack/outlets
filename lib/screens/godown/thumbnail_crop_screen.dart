import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../app_theme.dart';
import '../../widgets/common.dart' show thumbAspectLabel;

/// Interactive photo-editor style thumbnail cropper - FULL control.
///
/// The crop frame's aspect ratio is LOCKED (16:9 categories, 1:1
/// subcategories), but everything else is up to the user:
///
///  * The photo is rendered with BoxFit.CONTAIN, so the WHOLE photo is
///    always present in the scene - it can NEVER be pre-cut on open.
///    A tall purse opens fully visible (handle to base) with clean dark
///    bars beside it; zooming only ever reveals MORE of the photo.
///  * FREE PAN in all four directions - the photo can be moved however
///    the user wants; it is only gently pulled back so it never leaves
///    an empty frame.
///  * ZOOM both ways: zoom IN for a tight crop (photo covers the frame),
///    zoom OUT for extra clean dark padding around the whole subject.
///  * The frame shows grid + corner handles like a real editor.
///  * A LIVE exact preview mirrors precisely what Save will write, so
///    there are no surprises after saving.
///
/// Zoom 1.0 = whole photo fits (contain, nothing cut). The "Fill frame"
/// shortcut jumps to the zoom where the photo just covers the frame.
///
/// Save renders the frame 1:1 (WYSIWYG) to a JPEG and pops with its path.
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

  bool _didInit = false;

  /// Zoom floor: half the contain size - allows extra clean dark padding
  /// around the whole subject, but keeps the photo reasonably visible.
  static const double _minScale = 0.5;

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

  /// Contain scale of the image inside the frame (frame px per image px)
  /// - this is what BoxFit.contain paints at zoom 1.0: the WHOLE photo
  /// visible, letterboxed, nothing cut.
  double get _containScale {
    final img = _img;
    if (img == null || _frameW <= 0 || _frameH <= 0) return 1.0;
    return math.min(_frameW / img.width, _frameH / img.height);
  }

  /// Zoom (relative to contain, i.e. zoom 1.0) at which the photo just
  /// COVERS the frame with no background visible. This is the tightest
  /// "no dark bars" crop possible.
  double get _coverZoom {
    final img = _img;
    if (img == null || _frameW <= 0 || _frameH <= 0) return 1.0;
    final contain = math.min(_frameW / img.width, _frameH / img.height);
    final cover = math.max(_frameW / img.width, _frameH / img.height);
    return cover / contain;
  }

  /// Zoom ceiling: at least 4x contain, but always comfortably past the
  /// cover point so every photo (even a very tall one) can be zoomed to
  /// a full-bleed tight crop.
  double get _maxScale => math.max(4.0, _coverZoom * 1.25);

  /// The image rectangle (position + size) in FRAME coordinates for the
  /// current transformation. This is the single source of truth used by
  /// the clamp, the live preview and the save - so all three always
  /// agree on what is visible.
  ///
  /// The child of the InteractiveViewer is a frame-sized box with the
  /// photo painted CONTAIN + centered inside it, so at zoom 1.0 the
  /// photo rect is (centered contain rect); the matrix then maps it as
  /// left = tx + s * left0, etc.
  ui.Rect _imageRectInFrame() {
    final img = _img;
    final m = _ctrl.value;
    final s = m.storage[0] > 0 ? m.storage[0] : 1.0;
    final cs = _containScale;
    final iw = img?.width.toDouble() ?? 1.0;
    final ih = img?.height.toDouble() ?? 1.0;
    // Photo size inside the frame-sized child at zoom 1.0 (contain).
    final wImg0 = iw * cs;
    final hImg0 = ih * cs;
    return ui.Rect.fromLTWH(
      m.storage[12] + s * (_frameW - wImg0) / 2,
      m.storage[13] + s * (_frameH - hImg0) / 2,
      wImg0 * s,
      hImg0 * s,
    );
  }

  /// Unified pan clamp. For each axis:
  ///  - photo larger than the frame -> the frame must stay covered
  ///    (no empty background in that direction);
  ///  - photo smaller than the frame (zoomed out) -> the photo must stay
  ///    FULLY visible inside the frame (it can slide around with clean
  ///    padding around it, but never leave the frame).
  void _clampMatrix() {
    if (_img == null || _frameW <= 0 || _frameH <= 0) return;
    final m = _ctrl.value;
    final s = m.storage[0];
    if (s <= 0) return;
    final r = _imageRectInFrame();
    var left = r.left;
    var top = r.top;
    if (r.width >= _frameW) {
      left = left.clamp(_frameW - r.width, 0.0);
    } else {
      left = left.clamp(0.0, _frameW - r.width);
    }
    if (r.height >= _frameH) {
      top = top.clamp(_frameH - r.height, 0.0);
    } else {
      top = top.clamp(0.0, _frameH - r.height);
    }
    final cs = _containScale;
    final wImg0 = (_img?.width.toDouble() ?? 1.0) * cs;
    final hImg0 = (_img?.height.toDouble() ?? 1.0) * cs;
    // Invert _imageRectInFrame: left = tx + s * (fw - wImg0) / 2
    final tx = left - s * (_frameW - wImg0) / 2;
    final ty = top - s * (_frameH - hImg0) / 2;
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

  /// Sets the zoom to exactly [s] (slider / buttons), keeping the CENTER
  /// of the frame fixed, then applies the unified clamp.
  void _setScale(double s) {
    if (_frameW <= 0 || _frameH <= 0) return;
    final m = _ctrl.value;
    final old = _scale;
    final cx = (_frameW / 2 - m.storage[12]) / old;
    final cy = (_frameH / 2 - m.storage[13]) / old;
    _ctrl.value = Matrix4.identity()
      ..setEntry(0, 0, s)
      ..setEntry(1, 1, s)
      ..setEntry(0, 3, _frameW / 2 - cx * s)
      ..setEntry(1, 3, _frameH / 2 - cy * s);
    _clampMatrix();
  }

  /// Whole photo visible (contain fit, centered) - zoom 1.0, identity
  /// matrix. Nothing is ever pre-cut.
  void _fitWholePhoto() {
    _ctrl.value = Matrix4.identity();
    _clampMatrix();
  }

  Future<void> _save() async {
    final img = _img;
    if (img == null || _saving || _frameW <= 0) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      // WYSIWYG: render EXACTLY the current frame content - including
      // the clean dark background wherever the zoomed-out photo does
      // not reach - so the saved thumbnail matches the on-screen frame
      // and the live preview pixel for pixel.
      _clampMatrix();
      final r = _imageRectInFrame();
      final iw = img.width.toDouble();
      final ih = img.height.toDouble();
      final cs = _containScale;
      final s = _scale;

      // Output width: up to 960 px, never upscaling the photo more than
      // a small floor so zoomed-out saves stay crisp.
      var outW = 960.0;
      final noUpscale = _frameW / (cs * s);
      if (noUpscale < outW) outW = noUpscale;
      if (outW < 320) outW = 320;
      final outH = outW / widget.aspect;
      if (outW < 1 || outH < 1) throw StateError('output too small');

      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      // Clean dark background fill (same as the frame / live preview).
      canvas.drawRect(
        ui.Rect.fromLTWH(0, 0, outW, outH),
        ui.Paint()..color = AppColors.photoBg,
      );
      // The photo, positioned exactly like the frame shows it.
      final k = outW / _frameW;
      canvas.drawImageRect(
        img,
        ui.Rect.fromLTWH(0, 0, iw, ih),
        ui.Rect.fromLTWH(r.left * k, r.top * k, r.width * k, r.height * k),
        ui.Paint()
          ..filterQuality = ui.FilterQuality.high
          ..isAntiAlias = true,
      );
      final picture = recorder.endRecording();
      final rendered =
          await picture.toImage(outW.round(), outH.round());
      final data = await rendered.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) throw StateError('render failed');
      Uint8List bytes = data.buffer.asUint8List();

      // Compress to a light JPEG (same pipeline as other photos).
      try {
        final jpg = await FlutterImageCompress.compressWithList(
          bytes,
          minWidth: outW.round(),
          minHeight: outH.round(),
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
                              final img = _img;
                              if (img != null && !_didInit) {
                                // First layout with a decoded image:
                                // start at zoom 1.0 (identity) - the
                                // WHOLE photo is visible, contain fit,
                                // absolutely nothing pre-cut on open.
                                _didInit = true;
                                WidgetsBinding.instance
                                    .addPostFrameCallback((_) {
                                  if (mounted) _fitWholePhoto();
                                });
                              }
                              return SizedBox(
                                width: fw,
                                height: fh,
                                child: Stack(
                                  fit: StackFit.passthrough,
                                  children: [
                                    // The crop frame: the photo pans and
                                    // zooms inside it, the empty parts
                                    // show the same clean dark background
                                    // the saved thumbnail will have.
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(16),
                                      child: DecoratedBox(
                                        decoration: const BoxDecoration(
                                          color: AppColors.photoBg,
                                        ),
                                        child: InteractiveViewer(
                                          transformationController: _ctrl,
                                          minScale: _minScale,
                                          maxScale: _maxScale,
                                          boundaryMargin:
                                              const EdgeInsets.all(
                                                  double.infinity),
                                          onInteractionEnd: (_) =>
                                              _clampMatrix(),
                                          // CONTAIN, never cover: the
                                          // whole photo stays renderable
                                          // at every zoom - a cover fit
                                          // here would pre-cut the photo
                                          // (tall purse losing its top
                                          // and bottom) before the user
                                          // even touches anything.
                                          child: Image.file(
                                            File(widget.sourcePath),
                                            fit: BoxFit.contain,
                                          ),
                                        ),
                                      ),
                                    ),
                                    // Crop handles: corner brackets +
                                    // rule-of-thirds grid, editor style.
                                    IgnorePointer(
                                      child: CustomPaint(
                                        painter: _CropFramePainter(),
                                      ),
                                    ),
                                  ],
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
                      padding: const EdgeInsets.fromLTRB(20, 6, 20, 6),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.pan_tool_alt_outlined,
                              size: 18, color: AppColors.textDim),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              'Poori photo dikhti hai - drag karke set karo, '
                              'zoom IN for tight crop, zoom OUT for clean '
                              'dark padding. Frame stays locked at '
                              '${thumbAspectLabel(widget.aspect)}',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                  fontSize: 13, color: AppColors.textDim),
                            ),
                          ),
                        ],
                      ),
                    ),
                    // Zoom SLIDER + Fit / Fill shortcuts.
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
                                value:
                                    _scale.clamp(_minScale, _maxScale),
                                min: _minScale,
                                max: _maxScale,
                                onChanged: _saving ? null : _setScale,
                              ),
                            ),
                            const Icon(Icons.zoom_in,
                                size: 21, color: AppColors.textDim),
                            const SizedBox(width: 4),
                            _shortcutButton(
                              tooltip: 'Fit whole photo (nothing cut)',
                              icon: Icons.fit_screen_outlined,
                              onTap: _fitWholePhoto,
                            ),
                            _shortcutButton(
                              tooltip: 'Fill the frame (cover crop)',
                              icon: Icons.crop_free,
                              onTap: () => _setScale(_coverZoom),
                            ),
                          ],
                        ),
                      ),
                    ),
                    // LIVE EXACT PREVIEW - a miniature of the crop frame
                    // driven by the same transformation, showing exactly
                    // what Save will write (padding included).
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
                      child: Row(
                        children: [
                          _LivePreview(
                            sourcePath: widget.sourcePath,
                            aspect: widget.aspect,
                            controller: _ctrl,
                            frameW: _frameW,
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Text(
                              'Live preview - exactly what will be saved',
                              style: TextStyle(
                                  fontSize: 12.5,
                                  color: AppColors.textDim,
                                  fontWeight: FontWeight.w600),
                            ),
                          ),
                        ],
                      ),
                    ),
                    // BIG, impossible-to-miss Save button.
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

  Widget _shortcutButton({
    required String tooltip,
    required IconData icon,
    required VoidCallback onTap,
  }) {
    return IconButton(
      tooltip: tooltip,
      icon: Icon(icon, size: 22),
      color: AppColors.textDim,
      onPressed: _saving ? null : onTap,
    );
  }
}

/// Corner brackets + rule-of-thirds grid drawn on top of the crop frame,
/// like a real photo editor - makes it obvious what is being kept.
class _CropFramePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    // Rule-of-thirds grid.
    final grid = Paint()
      ..color = Colors.white.withValues(alpha: 0.16)
      ..strokeWidth = 1;
    for (final t in const [1 / 3, 2 / 3]) {
      canvas.drawLine(Offset(size.width * t, 0),
          Offset(size.width * t, size.height), grid);
      // Horizontal line: full width (it used to stop at size.width * t,
      // so the thirds lines were cut short).
      canvas.drawLine(Offset(0, size.height * t),
          Offset(size.width, size.height * t), grid);
    }
    // Frame outline.
    final outline = Paint()
      ..style = PaintingStyle.stroke
      ..color = Colors.white.withValues(alpha: 0.5)
      ..strokeWidth = 1.3;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(0.65, 0.65, size.width - 1.3, size.height - 1.3),
        const Radius.circular(15.5),
      ),
      outline,
    );
    // Corner brackets - the "crop handles".
    final handle = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.2
      ..color = Colors.white
      ..strokeCap = StrokeCap.round;
    const l = 24.0;
    const o = 4.0;
    void bracket(Offset corner, Offset dx, Offset dy) {
      canvas.drawLine(corner, corner + dx, handle);
      canvas.drawLine(corner, corner + dy, handle);
    }

    bracket(Offset(o, o), const Offset(l, 0), const Offset(0, l));
    bracket(Offset(size.width - o, o), const Offset(-l, 0), const Offset(0, l));
    bracket(Offset(o, size.height - o),
        const Offset(l, 0), const Offset(0, -l));
    bracket(Offset(size.width - o, size.height - o),
        const Offset(-l, 0), const Offset(0, -l));
  }

  @override
  bool shouldRepaint(covariant _CropFramePainter oldDelegate) => false;
}

/// A miniature of the crop frame that mirrors the live transformation -
/// a true WYSIWYG preview of the saved thumbnail.
class _LivePreview extends StatelessWidget {
  final String sourcePath;
  final double aspect;
  final TransformationController controller;
  final double frameW;

  const _LivePreview({
    required this.sourcePath,
    required this.aspect,
    required this.controller,
    required this.frameW,
  });

  @override
  Widget build(BuildContext context) {
    if (frameW <= 0) return const SizedBox.shrink();
    const pw = 124.0;
    final ph = pw / aspect;
    final z = pw / frameW;
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) => Container(
        width: pw,
        height: ph,
        decoration: BoxDecoration(
          color: AppColors.photoBg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppColors.border, width: 1.2),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(9),
          child: Transform(
            transform: (Matrix4.identity()..scale(z)).multiplied(
                  controller.value,
                ),
            // CONTAIN like the main frame, so the preview is a true
            // 1:1 miniature of it - whole photo, bars and all.
            child: Image.file(
              File(sourcePath),
              fit: BoxFit.contain,
            ),
          ),
        ),
      ),
    );
  }
}
