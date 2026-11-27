import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_theme.dart';
import '../data/image_store.dart';
import '../data/sync_service.dart';
import '../state/cart_provider.dart';

/// Shows a photo either from the app's private file (preferred) or from the
/// synced base64 copy that came from another device.
class SyncedImage extends StatelessWidget {
  final String? photoPath;
  final String? photoBase64;
  final BoxFit fit;
  final double? width;
  final double? height;

  /// Decodes the image at this pixel width instead of full resolution -
  /// big photos (e.g. 12MP) decode instantly and swipe without stutter.
  final int? cacheWidth;

  const SyncedImage({
    super.key,
    this.photoPath,
    this.photoBase64,
    this.fit = BoxFit.cover,
    this.width,
    this.height,
    this.cacheWidth,
  });

  @override
  Widget build(BuildContext context) {
    Widget? child;
    if (photoPath != null && photoPath!.isNotEmpty) {
      final f = File(ImageStore.absPathOf(photoPath!));
      if (f.existsSync()) {
        child = Image.file(f, fit: fit, width: width, height: height, cacheWidth: cacheWidth);
      }
    }
    if (child == null && photoBase64 != null && photoBase64!.isNotEmpty) {
      try {
        child = Image.memory(base64Decode(photoBase64!), fit: fit, width: width, height: height, cacheWidth: cacheWidth);
      } catch (_) {}
    }
    if (child == null) {
      return Container(
        width: width,
        height: height,
        color: AppColors.photoBg,
        alignment: Alignment.center,
        child: const Icon(Icons.image_outlined, size: 42, color: AppColors.textDim),
      );
    }
    return child;
  }
}

/// Photo-first card used across the catalog grids. The photo is CLEAN
/// (nothing written on it); the name sits in a solid bar BELOW the
/// thumbnail, so the image is never covered by text.
class ThumbCard extends StatelessWidget {
  final String? photoPath;
  final String? photoBase64;
  final String label;
  final Widget? badge;
  final VoidCallback? onTap;

  const ThumbCard({
    super.key,
    required this.photoPath,
    required this.photoBase64,
    required this.label,
    this.badge,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: AppColors.border, width: 1.2),
      ),
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // CLEAN thumbnail - no text over the photo.
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  SyncedImage(photoPath: photoPath, photoBase64: photoBase64),
                  if (badge != null) Positioned(top: 10, right: 10, child: badge!),
                ],
              ),
            ),
            // Name bar BELOW the thumbnail (outside the photo).
            Container(
              color: AppColors.barOverlay,
              padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 16.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.text,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Big +/- quantity stepper for buzurg-friendly tapping.
class QtyStepper extends StatelessWidget {
  final int value;
  final ValueChanged<int> onChanged;
  final double size;

  const QtyStepper({super.key, required this.value, required this.onChanged, this.size = 46});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: size + 8,
      decoration: BoxDecoration(
        color: AppColors.surface2,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border, width: 1.2),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _btn(Icons.remove, () { if (value > 1) onChanged(value - 1); }),
          SizedBox(
            width: size + 6,
            child: Text(
              '$value',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
            ),
          ),
          _btn(Icons.add, () => onChanged(value + 1)),
        ],
      ),
    );
  }

  Widget _btn(IconData icon, VoidCallback onTap) {
    return SizedBox(
      width: size,
      height: size,
      child: IconButton(
        padding: EdgeInsets.zero,
        onPressed: onTap,
        icon: Icon(icon, size: 26, color: AppColors.accent),
      ),
    );
  }
}

/// Simple friendly empty state.
class EmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;

  const EmptyState({super.key, required this.icon, required this.title, this.subtitle});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 34, vertical: 40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 64, color: AppColors.textDim),
            const SizedBox(height: 18),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
            ),
            if (subtitle != null) ...[
              const SizedBox(height: 8),
              Text(
                subtitle!,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 15, color: AppColors.textDim, height: 1.4),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Cloud sync status pill for app bars. Tap to force a sync.
class SyncPill extends StatelessWidget {
  const SyncPill({super.key});

  @override
  Widget build(BuildContext context) {
    final s = SyncService.I;
    return AnimatedBuilder(
      animation: s,
      builder: (context, _) {
        final IconData icon;
        final Color color;
        if (s.syncing) {
          icon = Icons.sync;
          color = AppColors.accent;
        } else if (s.lastSyncAt != null) {
          icon = Icons.cloud_done_outlined;
          color = AppColors.ok;
        } else {
          icon = Icons.cloud_off_outlined;
          color = AppColors.textDim;
        }
        return IconButton(
          tooltip: s.syncing ? 'Syncing...' : 'Sync now',
          icon: Icon(icon, color: color),
          onPressed: s.syncing ? null : () => s.run(),
        );
      },
    );
  }
}

/// Cart icon with a golden item-count badge.
class CartButton extends StatelessWidget {
  const CartButton({super.key});

  @override
  Widget build(BuildContext context) {
    return Consumer<CartProvider>(
      builder: (context, cart, _) {
        return Stack(
          alignment: Alignment.center,
          children: [
            IconButton(
              tooltip: 'My Cart',
              icon: const Icon(Icons.shopping_cart_outlined),
              onPressed: () => Navigator.of(context).pushNamed('/cart'),
            ),
            if (cart.count > 0)
              Positioned(
                top: 6,
                right: 4,
                child: Container(
                  padding: const EdgeInsets.all(4),
                  decoration: const BoxDecoration(color: AppColors.accent, shape: BoxShape.circle),
                  constraints: const BoxConstraints(minWidth: 20, minHeight: 20),
                  child: Text(
                    '${cart.count}',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      color: AppColors.onAccent,
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Rounded status chip (PENDING = gold, DONE = green).
class StatusChip extends StatelessWidget {
  final bool packed;
  const StatusChip({super.key, required this.packed});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: packed ? AppColors.ok : AppColors.accent,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        packed ? 'DONE' : 'PENDING',
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.6,
          color: packed ? Colors.black : AppColors.onAccent,
        ),
      ),
    );
  }
}

String timeAgo(int ms) {
  final d = DateTime.now().millisecondsSinceEpoch - ms;
  if (d < 60 * 1000) return 'just now';
  if (d < 3600 * 1000) return '${d ~/ 60000} min ago';
  if (d < 24 * 3600 * 1000) return '${d ~/ 3600000} hr ago';
  return '${d ~/ 86400000} days ago';
}

/// Photo-gallery tile that shows the image in its NATURAL aspect ratio
/// (16:9, 1:1, 4:3 - whatever the photo is) instead of cropping it. The
/// tile measures the image once, then sizes itself so the FULL image is
/// visible (BoxFit.contain) with a clean label bar underneath - nothing
/// covers the photo. Designed for staggered/masonry grids where every
/// tile can have its own height.
class NaturalGalleryCard extends StatefulWidget {
  final String? photoPath;
  final String? photoBase64;
  final String label;
  final String? sublabel;
  final Widget? badge; // e.g. red OUT OF STOCK chip
  final VoidCallback? onTap;

  const NaturalGalleryCard({
    super.key,
    required this.photoPath,
    required this.photoBase64,
    required this.label,
    this.sublabel,
    this.badge,
    this.onTap,
  });

  @override
  State<NaturalGalleryCard> createState() => _NaturalGalleryCardState();
}

class _NaturalGalleryCardState extends State<NaturalGalleryCard> {
  double? _aspect;

  @override
  void initState() {
    super.initState();
    _measureImage();
  }

  @override
  void didUpdateWidget(NaturalGalleryCard old) {
    super.didUpdateWidget(old);
    if (old.photoPath != widget.photoPath ||
        old.photoBase64 != widget.photoBase64) {
      _aspect = null;
      _measureImage();
    }
  }

  /// Decodes the image header once to learn its natural aspect ratio.
  void _measureImage() {
    ImageProvider? provider;
    if (widget.photoPath != null && widget.photoPath!.isNotEmpty) {
      final f = File(ImageStore.absPathOf(widget.photoPath!));
      if (f.existsSync()) provider = FileImage(f);
    }
    provider ??= _memoryProvider();
    if (provider == null) {
      if (mounted) setState(() => _aspect = 1.0);
      return;
    }
    late ImageStream stream;
    try {
      stream = provider.resolve(const ImageConfiguration());
    } catch (_) {
      return;
    }
    late ImageStreamListener listener;
    listener = ImageStreamListener((info, _) {
      final w = info.image.width;
      final h = info.image.height;
      var a = w > 0 && h > 0 ? w / h : 1.0;
      // Keep tiles in a sane range so extreme panoramas / screenshots
      // do not break the gallery flow.
      if (a < 0.62) a = 0.62;
      if (a > 2.2) a = 2.2;
      if (mounted) setState(() => _aspect = a);
      stream.completer?.removeListener(listener);
    }, onError: (_, __) {});
    stream.completer?.addListener(listener);
  }

  ImageProvider? _memoryProvider() {
    final b64 = widget.photoBase64;
    if (b64 == null || b64.isEmpty) return null;
    try {
      return MemoryImage(base64Decode(b64));
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final aspect = _aspect ?? 1.0;
    return Material(
      color: AppColors.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: AppColors.border, width: 1.2),
      ),
      child: InkWell(
        onTap: widget.onTap,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Full image at its natural aspect ratio - auto-adjusting.
            LayoutBuilder(
              builder: (context, cons) {
                final height = cons.maxWidth / aspect;
                return SizedBox(
                  height: height,
                  width: double.infinity,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      SyncedImage(
                        photoPath: widget.photoPath,
                        photoBase64: widget.photoBase64,
                        fit: BoxFit.contain,
                      ),
                      if (widget.badge != null)
                        Positioned(top: 8, right: 8, child: widget.badge!),
                    ],
                  ),
                );
              },
            ),
            // Clean label bar below the photo (nothing covering it).
            Container(
              color: AppColors.barOverlay,
              padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: AppColors.text),
                  ),
                  if (widget.sublabel != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      widget.sublabel!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12.5, color: AppColors.textDim),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Small red "OUT OF STOCK" chip used on gallery tiles.
class OutOfStockBadge extends StatelessWidget {
  const OutOfStockBadge({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: AppColors.danger,
        borderRadius: BorderRadius.circular(8),
      ),
      child: const Text(
        'OUT OF STOCK',
        style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w900, color: Colors.black),
      ),
    );
  }
}

/// A photo shown at its NATURAL aspect ratio (Pinterest style: any ratio -
/// 16:9, 1:1, 4:3 - simply fits, nothing is cropped or squeezed), with an
/// optional small overlay button INSIDE the photo (top-right) and an
/// optional tap action. The image header is decoded once to learn its
/// ratio, so the widget sizes itself correctly.
class NaturalPhoto extends StatefulWidget {
  final String? photoPath;
  final String? photoBase64;
  /// If set, the photo box always uses THIS aspect ratio (width/height)
  /// and the image is center-cropped to fill it (BoxFit.cover) - no
  /// measuring needed. Category tiles pass 1.0 (square), subcategory
  /// tiles 16/9. Leave null for the natural Pinterest ratio.
  final double? fixedAspect;
  /// Small button placed INSIDE the photo (top-right), e.g. the red
  /// Out of Stock toggle. Its taps do NOT trigger [onTap].
  final Widget? overlay;
  final VoidCallback? onTap;
  final BoxFit fit;

  const NaturalPhoto({
    super.key,
    this.photoPath,
    this.photoBase64,
    this.fixedAspect,
    this.overlay,
    this.onTap,
    this.fit = BoxFit.contain,
  });

  @override
  State<NaturalPhoto> createState() => _NaturalPhotoState();
}

class _NaturalPhotoState extends State<NaturalPhoto> {
  double? _aspect;

  @override
  void initState() {
    super.initState();
    if (widget.fixedAspect == null) _measureImage();
  }

  @override
  void didUpdateWidget(NaturalPhoto old) {
    super.didUpdateWidget(old);
    if (widget.fixedAspect != null) return;
    if (old.photoPath != widget.photoPath ||
        old.photoBase64 != widget.photoBase64) {
      _aspect = null;
      _measureImage();
    }
  }

  void _measureImage() {
    ImageProvider? provider;
    if (widget.photoPath != null && widget.photoPath!.isNotEmpty) {
      final f = File(ImageStore.absPathOf(widget.photoPath!));
      if (f.existsSync()) provider = FileImage(f);
    }
    if (provider == null && widget.photoBase64 != null && widget.photoBase64!.isNotEmpty) {
      try {
        provider = MemoryImage(base64Decode(widget.photoBase64!));
      } catch (_) {}
    }
    if (provider == null) {
      if (mounted) setState(() => _aspect = 1.0);
      return;
    }
    late ImageStream stream;
    try {
      stream = provider.resolve(const ImageConfiguration());
    } catch (_) {
      return;
    }
    late ImageStreamListener listener;
    listener = ImageStreamListener((info, _) {
      final w = info.image.width;
      final h = info.image.height;
      var a = w > 0 && h > 0 ? w / h : 1.0;
      if (a < 0.62) a = 0.62;
      if (a > 2.2) a = 2.2;
      if (mounted) setState(() => _aspect = a);
      stream.completer?.removeListener(listener);
    }, onError: (_, __) {});
    stream.completer?.addListener(listener);
  }

  @override
  Widget build(BuildContext context) {
    final aspect = widget.fixedAspect ?? _aspect ?? 1.0;
    return LayoutBuilder(
      builder: (context, cons) {
        final height = cons.maxWidth / aspect;
        return GestureDetector(
          onTap: widget.onTap,
          child: SizedBox(
            height: height,
            width: double.infinity,
            child: Stack(
              fit: StackFit.expand,
              children: [
                SyncedImage(
                  photoPath: widget.photoPath,
                  photoBase64: widget.photoBase64,
                  // Fixed-ratio boxes crop to fill; natural-ratio boxes fit.
                  fit: widget.fixedAspect != null ? BoxFit.cover : widget.fit,
                ),
                if (widget.overlay != null)
                  Positioned(top: 10, right: 10, child: widget.overlay!),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Photo with smooth double-tap zoom + pinch-to-zoom that STAYS LOCKED
/// in place while zoomed: [onLockChanged] reports true while the photo
/// is zoomed (or animating a zoom in), so the parent can freeze the
/// page-swipe (e.g. PageView physics) until the user zooms back out -
/// the neighbouring image can never slide in over a zoomed photo.
///
/// - The photo fits ANY aspect ratio (BoxFit.contain), never touching
///   borders or buttons.
/// - At 1x the pan recognizers stay off, so horizontal swiping between
///   photos remains perfectly smooth.
class ZoomablePhoto extends StatefulWidget {
  final Widget child;
  final TransformationController controller;
  final double doubleTapZoom;
  final ValueChanged<bool>? onLockChanged;

  const ZoomablePhoto({
    super.key,
    required this.child,
    required this.controller,
    this.doubleTapZoom = 2.6,
    this.onLockChanged,
  });

  @override
  State<ZoomablePhoto> createState() => _ZoomablePhotoState();
}

class _ZoomablePhotoState extends State<ZoomablePhoto>
    with SingleTickerProviderStateMixin {
  static const Duration _kZoomDuration = Duration(milliseconds: 220);

  TapDownDetails? _lastDoubleTap;
  bool _zoomed = false;
  AnimationController? _anim;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_syncZoomState);
  }

  @override
  void didUpdateWidget(ZoomablePhoto old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_syncZoomState);
      widget.controller.addListener(_syncZoomState);
    }
  }

  @override
  void dispose() {
    _anim?.dispose();
    widget.controller.removeListener(_syncZoomState);
    super.dispose();
  }

  void _syncZoomState() {
    final z = widget.controller.value.getMaxScaleOnAxis() > 1.01;
    if (z != _zoomed) {
      _zoomed = z;
      widget.onLockChanged?.call(z);
      if (mounted) setState(() {});
    }
  }

  Matrix4 _matrixFor(Offset pos, double scale) => Matrix4.identity()
    ..translate(-pos.dx * (scale - 1), -pos.dy * (scale - 1))
    ..scale(scale);

  /// Smoothly animates between two zoom matrices (double-tap in/out) with
  /// an ease-out curve.
  void _animateTo(Matrix4 target, {bool zoomingIn = false}) {
    _anim?.dispose();
    if (zoomingIn) widget.onLockChanged?.call(true);
    final begin = widget.controller.value.clone();
    final from = begin.storage;
    final to = target.storage;
    final controller = AnimationController(vsync: this, duration: _kZoomDuration);
    _anim = controller;
    controller.addListener(() {
      if (!mounted) return;
      final t = Curves.easeOutCubic.transform(controller.value);
      final m = List<double>.generate(16, (i) => from[i] + (to[i] - from[i]) * t);
      widget.controller.value = Matrix4.fromList(m);
    });
    controller.forward();
  }

  void _onDoubleTap() {
    if (_zoomed) {
      _animateTo(Matrix4.identity());
      return;
    }
    final pos = _lastDoubleTap?.localPosition ?? Offset.zero;
    _animateTo(_matrixFor(pos, widget.doubleTapZoom), zoomingIn: true);
  }

  @override
  Widget build(BuildContext context) {
    return InteractiveViewer(
      transformationController: widget.controller,
      minScale: 1.0,
      maxScale: 5.0,
      // Pan disabled at 1x so single-finger swipes flow to the PageView;
      // pinch-to-zoom is always enabled. While zoomed the photo is LOCKED
      // inside its own area (pan is clamped to the photo's bounds).
      panEnabled: _zoomed,
      scaleEnabled: true,
      onInteractionStart: (_) => _anim?.stop(),
      child: GestureDetector(
        onDoubleTapDown: (d) => _lastDoubleTap = d,
        onDoubleTap: _onDoubleTap,
        child: widget.child,
      ),
    );
  }
}

/// The OUTLET brand wordmark - a clean, bold, rounded geometric LOWERCASE
/// "outlet" ("out" white + "let" accent) in one straight horizontal line,
/// like the app icon laid out sideways. No tagline. Every letter is
/// animated:
///   1. staggered slide-up + fade entrance, then
///   2. an endless gentle wave (each letter bobs slightly out of phase),
///   3. with a soft shimmer sweeping across the whole wordmark.
class OutletLogo extends StatefulWidget {
  final double height;
  const OutletLogo({super.key, this.height = 30});

  @override
  State<OutletLogo> createState() => _OutletLogoState();
}

class _OutletLogoState extends State<OutletLogo>
    with TickerProviderStateMixin {
  late final AnimationController _intro = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
  )..forward();
  late final AnimationController _wave = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2600),
  )..repeat();

  // Lowercase rounded wordmark: "out" (white) + "let" (accent).
  static const List<String> _letters = ['o', 'u', 't', 'l', 'e', 't'];
  static const int _goldFrom = 3; // letters[3..5] ("let") use the accent

  @override
  void dispose() {
    _intro.dispose();
    _wave.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final h = widget.height;
    final fontSize = h * 0.92;
    const letterSpacing = 0.5;

    return AnimatedBuilder(
      animation: Listenable.merge([_intro, _wave]),
      builder: (context, _) {
        final introMs = _intro.value * 1500;
        final waveT = _wave.value;
        // Shimmer band position: sweeps left -> right once per wave cycle.
        final sweep = waveT * 2.4 - 0.7;

        return ShaderMask(
          blendMode: BlendMode.srcATop,
          shaderCallback: (bounds) => LinearGradient(
            begin: Alignment(sweep - 0.35, 0),
            end: Alignment(sweep + 0.35, 0),
            colors: const [
              Color(0x009CC2F5),
              Color(0x669CC2F5),
              Color(0xCCFFFFFF),
              Color(0x669CC2F5),
              Color(0x009CC2F5),
            ],
            stops: const [0.0, 0.35, 0.5, 0.65, 1.0],
          ).createShader(bounds),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (var i = 0; i < _letters.length; i++) _letter(i, fontSize, letterSpacing, introMs, waveT, h),
            ],
          ),
        );
      },
    );
  }

  Widget _letter(int i, double fontSize, double letterSpacing,
      double introMs, double waveT, double h) {
    // Staggered entrance: each letter starts 130ms after the previous one.
    final p = ((introMs - i * 130) / 450).clamp(0.0, 1.0);
    final eased = Curves.easeOutCubic.transform(p);
    // Endless gentle wave: every letter bobs slightly, out of phase.
    final bob = math.sin(2 * math.pi * waveT - i * 0.55) * h * 0.055;
    final dy = (1 - eased) * h * 0.6 + bob;

    return Opacity(
      opacity: eased,
      child: Transform.translate(
        offset: Offset(0, dy),
        child: Text(
          _letters[i],
          style: TextStyle(
            fontSize: fontSize,
            // Poppins ExtraBold: thick, modern, rounded geometric sans.
            fontFamily: 'Poppins',
            fontWeight: FontWeight.w800,
            letterSpacing: letterSpacing,
            color: i >= _goldFrom ? AppColors.accent : AppColors.text,
            height: 1.0,
          ),
        ),
      ),
    );
  }
}

/// The brand CLOUD, extracted from the official app icon as a transparent
/// PNG (white cloud + soft ice-blue overlay). It drifts and breathes
/// gently - a calm "floating in the sky" motion, never distracting.
class AnimatedCloud extends StatefulWidget {
  /// Visual height of the cloud. The cloud artwork is wide (~1.84:1),
  /// so width = height * 1.84.
  final double height;
  const AnimatedCloud({super.key, this.height = 30});

  @override
  State<AnimatedCloud> createState() => _AnimatedCloudState();
}

class _AnimatedCloudState extends State<AnimatedCloud>
    with SingleTickerProviderStateMixin {
  late final AnimationController _float = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 3600),
  )..repeat();

  @override
  void dispose() {
    _float.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final h = widget.height;
    return AnimatedBuilder(
      animation: _float,
      builder: (context, _) {
        final t = _float.value;
        // Gentle vertical bob + a slight horizontal drift, out of phase,
        // plus a very subtle "breathing" scale.
        final bob = math.sin(2 * math.pi * t) * h * 0.045;
        final drift = math.sin(2 * math.pi * t + math.pi / 3) * h * 0.028;
        final breathe = 1.0 + math.sin(2 * math.pi * t + math.pi / 2) * 0.018;
        return Transform.translate(
          offset: Offset(drift, bob),
          child: Transform.scale(
            scale: breathe,
            child: Image.asset(
              'assets/cloud_logo.png',
              height: h,
              fit: BoxFit.contain,
              filterQuality: FilterQuality.medium,
            ),
          ),
        );
      },
    );
  }
}

/// Full brand lockup for headers: the animated cloud on the LEFT + the
/// animated "outlet" wordmark on the RIGHT - medium size, balanced so it
/// reads clearly without shouting. Used on the catalog home, godown,
/// login and admin screens.
class BrandMark extends StatelessWidget {
  final double height;
  const BrandMark({super.key, this.height = 30});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        AnimatedCloud(height: height * 0.90),
        SizedBox(width: height * 0.24),
        OutletLogo(height: height),
      ],
    );
  }
}
