import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_theme.dart';
import '../data/image_store.dart';
import '../data/sync_service.dart';
import '../state/cart_provider.dart';

/// Shows a photo either from the app's private file (preferred) or from the
/// synced base64 copy that came from another device.
///
/// PERFORMANCE - this widget paints on every catalog / inventory / order
/// screen, so it is the #1 scroll-smoothness lever:
///  * Photos decode at SCREEN resolution by default (auto cacheWidth) -
///    a 12 MP camera photo paints at ~1080 px wide instead of 4000 px,
///    so scrolling never stutters on a big photo.
///  * base64 strings are decoded ONCE into a small static cache. A
///    rebuild reuses the SAME bytes, so Flutter sees the SAME
///    ImageProvider and reuses the already-decoded image - no re-decode
///    and no one-frame blank flash when a button (e.g. Out of Stock)
///    rebuilds the screen.
///  * gaplessPlayback keeps the previous frame visible while a provider
///    resolves, and RepaintBoundary stops photo repaints from cascading
///    into the whole screen.
class SyncedImage extends StatelessWidget {
  final String? photoPath;
  final String? photoBase64;
  final BoxFit fit;
  final double? width;
  final double? height;

  /// Decodes the image at this pixel width instead of full resolution -
  /// big photos (e.g. 12MP) decode instantly and swipe without stutter.
  /// Leave null to auto-size to the widget's own [width] or the screen.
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

  /// base64 -> bytes, decoded at most ONCE per string (small LRU cache).
  /// Returning the SAME Uint8List for the same string makes MemoryImage
  /// equal across rebuilds, so the decoded image is reused instead of
  /// the picture disappearing for a frame while it re-decodes.
  static const int _maxDecoded = 24;
  static final LinkedHashMap<String, Uint8List> _b64Cache = LinkedHashMap();

  /// Total bytes pinned by the cache (values + keys). A pure entry-count
  /// cap allowed ~20 MB of compressed photos + ~20 MB of key strings on
  /// low-end phones - the byte budget bounds the real cost.
  static int _b64CacheBytes = 0;
  static const int _b64CacheMaxBytes = 20 * 1024 * 1024;

  static Uint8List decodeBase64Once(String b64) {
    final hit = _b64Cache.remove(b64);
    if (hit != null) {
      _b64Cache[b64] = hit;
      return hit;
    }
    final bytes = base64Decode(b64);
    _b64Cache[b64] = bytes;
    _b64CacheBytes += bytes.lengthInBytes + b64.length;
    while (_b64Cache.length > _maxDecoded ||
        (_b64CacheBytes > _b64CacheMaxBytes && _b64Cache.length > 4)) {
      final eldest = _b64Cache.keys.first;
      final removed = _b64Cache.remove(eldest);
      _b64CacheBytes -= (removed?.lengthInBytes ?? 0) + eldest.length;
      if (_b64Cache.isEmpty) break;
    }
    return bytes;
  }

  /// Pixel width to decode at: explicit [cacheWidth] > this widget's own
  /// box [width] > the physical screen width. Never decodes larger than
  /// needed for a crisp paint.
  int? _decodeWidth(BuildContext context) {
    if (cacheWidth != null && cacheWidth! > 0) return cacheWidth;
    double? logical;
    if (width != null && width! > 0) logical = width;
    try {
      final mq = MediaQuery.of(context);
      logical ??= mq.size.width;
      if (logical > 0 && mq.devicePixelRatio > 0) {
        return (logical * mq.devicePixelRatio).round();
      }
    } catch (_) {}
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final cw = _decodeWidth(context);
    Widget? child;
    if (photoPath != null && photoPath!.isNotEmpty) {
      final f = File(ImageStore.absPathOf(photoPath!));
      if (f.existsSync()) {
        child = Image.file(
          f,
          fit: fit,
          width: width,
          height: height,
          cacheWidth: cw,
          gaplessPlayback: true,
        );
      }
    }
    if (child == null && photoBase64 != null && photoBase64!.isNotEmpty) {
      try {
        child = Image.memory(
          decodeBase64Once(photoBase64!),
          fit: fit,
          width: width,
          height: height,
          cacheWidth: cw,
          gaplessPlayback: true,
        );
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
    // Isolate the photo in its own layer: a photo repaint (or a provider
    // rebuild after tapping a button) can never force the rest of the
    // screen to repaint - that cascade was the "blink".
    return RepaintBoundary(child: child);
  }
}

// ----------------------------------------------------------------------------
// THUMBNAIL ASPECT RATIO RULES (single source of truth).
// Category thumbnails are ALWAYS wide 16:9, subcategory thumbnails are
// ALWAYS square 1:1 - on EVERY screen (catalog, inventory, manager).
// Use [RatioThumb] so the shape can never drift between screens.
// ----------------------------------------------------------------------------

/// Category thumbnails: strict 16:9 (wide).
const double kCategoryThumbAspect = 16 / 9;

/// Subcategory thumbnails: strict 1:1 (square).
const double kSubcategoryThumbAspect = 1.0;

/// Human label for a thumbnail aspect (for cropper titles / hints).
String thumbAspectLabel(double aspect) {
  if ((aspect - 1.0).abs() < 0.01) return '1:1';
  if ((aspect - 16 / 9).abs() < 0.05) return '16:9';
  return aspect.toStringAsFixed(2);
}

/// A thumbnail box with an EXACT, locked aspect ratio (16:9 for
/// categories, 1:1 for subcategories). The photo is center-cropped to
/// fill (never stretched), so every screen shows the same clean shape.
class RatioThumb extends StatelessWidget {
  final String? photoPath;
  final String? photoBase64;

  /// [kCategoryThumbAspect] or [kSubcategoryThumbAspect].
  final double aspect;

  /// Optional fixed width; the height follows from the aspect ratio.
  final double? width;
  final BorderRadius radius;

  const RatioThumb({
    super.key,
    required this.photoPath,
    required this.photoBase64,
    required this.aspect,
    this.width,
    this.radius = const BorderRadius.all(Radius.circular(12)),
  });

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: radius,
      child: SizedBox(
        width: width,
        child: AspectRatio(
          aspectRatio: aspect,
          child: SyncedImage(photoPath: photoPath, photoBase64: photoBase64),
        ),
      ),
    );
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
/// The buttons fire RELATIVE steps ([onPlus] / [onMinus]) instead of an
/// absolute value: a rapid second tap used to read a stale `value` and
/// compute the wrong absolute quantity (1 tapped 4x fast -> stuck at 2).
class QtyStepper extends StatelessWidget {
  final int value;
  final VoidCallback? onPlus;
  final VoidCallback? onMinus;
  final double size;

  const QtyStepper({
    super.key,
    required this.value,
    required this.onPlus,
    required this.onMinus,
    this.size = 46,
  });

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
          _btn(Icons.remove, () => onMinus?.call()),
          SizedBox(
            width: size + 6,
            child: Text(
              '$value',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
            ),
          ),
          _btn(Icons.add, () => onPlus?.call()),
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
/// Shows a warning state (cloud with a badge) when items are waiting to
/// sync - a permanently failing push was invisible before; now the
/// vendor always sees that something has not reached the cloud yet.
/// While a sync RUNS the sync icon spins smoothly (idle = static).
class SyncPill extends StatelessWidget {
  const SyncPill();

  /// Opens a sheet listing the documents that failed in the last run.
  /// Shows only entity type, local id and a sanitized error code - no
  /// customer names, mobiles, notes or photos ever leave this screen.
  void _showFailures(BuildContext context) {
    final s = SyncService.I;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (sheetContext) => AnimatedBuilder(
        animation: s,
        builder: (context, _) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Icon(Icons.cloud_off_outlined, color: AppColors.danger),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Text(
                        'Sync problems',
                        style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                const Text(
                  'These items could not reach the cloud. Nothing was deleted - they retry automatically.',
                  style: TextStyle(fontSize: 13.5, color: AppColors.textDim, height: 1.4),
                ),
                const SizedBox(height: 12),
                if (s.failures.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 18),
                    child: Text(
                      'No current failures.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppColors.textDim),
                    ),
                  )
                else
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 320),
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: s.failures.length,
                      itemBuilder: (context, i) {
                        final f = s.failures[i];
                        return Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: AppColors.surface2,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: AppColors.border),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.error_outline,
                                  color: AppColors.danger, size: 20),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(f.entity,
                                        style: const TextStyle(
                                            fontSize: 14, fontWeight: FontWeight.w700)),
                                    const SizedBox(height: 2),
                                    Text('id ${f.id} - ${f.reason}',
                                        style: const TextStyle(
                                            fontSize: 12.5, color: AppColors.textDim)),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: s.runActive
                            ? null
                            : () {
                                Navigator.of(sheetContext).pop();
                                s.run(force: s.runStuck);
                              },
                        icon: const Icon(Icons.refresh),
                        label: const Text('Retry now'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    OutlinedButton(
                      onPressed: s.clearFailures,
                      child: const Text('Dismiss'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = SyncService.I;
    return AnimatedBuilder(
      animation: s,
      builder: (context, _) {
        final hasFailures = s.failures.isNotEmpty;
        final stuck = s.runStuck;
        final running = s.runActive;
        final IconData icon;
        final Color color;
        final String tooltip;
        if (running) {
          icon = Icons.sync;
          color = AppColors.accent;
          tooltip = 'Syncing...';
        } else if (stuck) {
          // A run older than SyncService.stuckAfter: the watchdog has
          // released the guard, so THIS tap always starts a fresh run.
          icon = Icons.sync_problem;
          color = AppColors.danger;
          tooltip = 'Sync is taking too long - tap to retry';
        } else if (hasFailures) {
          icon = Icons.error_outline;
          color = AppColors.danger;
          tooltip = '${s.failures.length} item${s.failures.length == 1 ? '' : 's'} failed to sync - tap for details';
        } else if (s.pendingCount > 0 || s.lastPushFailed) {
          icon = Icons.cloud_upload_outlined;
          color = s.pendingCount > 0 ? Colors.orange : AppColors.textDim;
          tooltip = s.pendingCount > 0
              ? '${s.pendingCount} item${s.pendingCount == 1 ? '' : 's'} waiting to sync - tap to retry'
              : 'Last sync did not finish - tap to retry';
        } else if (s.lastSyncAt != null) {
          icon = Icons.cloud_done_outlined;
          color = AppColors.ok;
          tooltip = 'All changes synced';
        } else {
          icon = Icons.cloud_off_outlined;
          color = AppColors.textDim;
          tooltip = 'Sync now';
        }
        final badge = hasFailures ? s.failures.length : s.pendingCount;
        return IconButton(
          tooltip: tooltip,
          icon: Stack(
            alignment: Alignment.center,
            children: [
              _SpinningSyncIcon(
                spinning: s.syncing,
                child: Icon(icon, color: color),
              ),
              if (!s.syncing && badge > 0)
                Positioned(
                  top: 6,
                  right: 4,
                  child: Container(
                    padding: const EdgeInsets.all(2.5),
                    decoration: BoxDecoration(
                      color: hasFailures ? AppColors.danger : Colors.orange,
                      shape: BoxShape.circle,
                    ),
                    constraints: const BoxConstraints(minWidth: 13, minHeight: 13),
                    child: Text(
                      '${badge > 9 ? '9+' : badge}',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                          fontSize: 8, fontWeight: FontWeight.w900, color: Colors.black),
                    ),
                  ),
                ),
            ],
          ),
          onPressed: running
              ? null
              : () {
                  if (stuck) {
                    // The watchdog released a wedged run: this tap must
                    // answer immediately instead of being swallowed by
                    // the old `syncing` guard.
                    s.run(force: true);
                  } else if (hasFailures) {
                    _showFailures(context);
                  } else {
                    s.run();
                  }
                },
        );
      },
    );
  }
}

/// The sync icon while a sync is running: a smooth continuous
/// rotation; idle = a clean static icon (no animation, no battery).
class _SpinningSyncIcon extends StatefulWidget {
  const _SpinningSyncIcon({required this.spinning, required this.child});

  final bool spinning;
  final Widget child;

  @override
  State<_SpinningSyncIcon> createState() => _SpinningSyncIconState();
}

class _SpinningSyncIconState extends State<_SpinningSyncIcon>
    with SingleTickerProviderStateMixin {
  // Created EAGERLY in initState (never a lazy `late final`): dispose()
  // must be able to run without constructing the controller at a point
  // where the element tree is already deactivated.
  late final AnimationController _spin;

  @override
  void initState() {
    super.initState();
    _spin = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    );
    if (widget.spinning) _spin.repeat();
  }

  @override
  void didUpdateWidget(_SpinningSyncIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.spinning == oldWidget.spinning) return;
    widget.spinning ? _spin.repeat() : _spin.stop();
  }

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.spinning) return widget.child;
    return RotationTransition(turns: _spin, child: widget.child);
  }
}

/// Cart icon with a golden item-count badge.
class CartButton extends StatelessWidget {
  const CartButton();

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

/// Rounded status chip (PENDING = gold, DONE = green, CANCELLED = red).
class StatusChip extends StatelessWidget {
  final String status;
  const StatusChip({super.key, required this.status});

  @override
  Widget build(BuildContext context) {
    final packed = status == 'packed';
    final cancelled = status == 'cancelled';
    final color = cancelled
        ? AppColors.danger
        : packed
            ? AppColors.ok
            : AppColors.accent;
    final label = cancelled ? 'CANCELLED' : (packed ? 'DONE' : 'PENDING');
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.6,
          color: cancelled ? Colors.black : (packed ? Colors.black : AppColors.onAccent),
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
  /// The measurement decode is TINY (24 px wide for file photos, and the
  /// shared cached bytes for base64 photos), so measuring a tile never
  /// decodes a full 12 MP photo on the UI thread.
  void _measureImage() {
    ImageProvider? provider;
    if (widget.photoPath != null && widget.photoPath!.isNotEmpty) {
      final f = File(ImageStore.absPathOf(widget.photoPath!));
      if (f.existsSync()) provider = ResizeImage(FileImage(f), width: 24);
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
      // Aspect measurement only needs w/h - decode the cached bytes at
      // a TINY width (24 px) instead of full resolution. A 12 MP base64
      // photo used to decode at full size here just to learn its ratio
      // (~48 MB of raw pixels per tile, on top of the display decode).
      return ResizeImage(
        MemoryImage(SyncedImage.decodeBase64Once(b64)),
        width: 24,
        policy: ResizeImagePolicy.fit,
      );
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
  const OutOfStockBadge();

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

  /// Measures the natural aspect ratio with a TINY decode (24 px wide for
  /// file photos; the shared cached bytes for base64 photos) - never a
  /// full-resolution decode just to learn the ratio.
  void _measureImage() {
    ImageProvider? provider;
    if (widget.photoPath != null && widget.photoPath!.isNotEmpty) {
      final f = File(ImageStore.absPathOf(widget.photoPath!));
      if (f.existsSync()) provider = ResizeImage(FileImage(f), width: 24);
    }
    if (provider == null && widget.photoBase64 != null && widget.photoBase64!.isNotEmpty) {
      try {
        // Tiny decode (24 px): measuring the ratio must never decode a
        // full-resolution photo (see NaturalGalleryCard._memoryProvider).
        provider = ResizeImage(
          MemoryImage(SyncedImage.decodeBase64Once(widget.photoBase64!)),
          width: 24,
          policy: ResizeImagePolicy.fit,
        );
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

/// The OUTLET brand wordmark - the EXACT "outlet" lettering from the
/// official brand artwork, extracted as a transparent high-res PNG
/// (assets/outlet_wordmark.png). No font substitution, so the header
/// matches the brand sample pixel-for-pixel: same rounded letterforms,
/// same weight, same pure white - and because it is an image with an
/// intrinsic aspect ratio it can never be clipped or reflowed.
class OutletLogo extends StatelessWidget {
  final double height;
  const OutletLogo({super.key, this.height = 30});

  @override
  Widget build(BuildContext context) {
    return Image.asset(
      'assets/outlet_wordmark.png',
      height: height,
      fit: BoxFit.contain,
      filterQuality: FilterQuality.medium,
    );
  }
}

/// The brand CLOUD, extracted from the official app icon as a transparent
/// PNG (white cloud + soft ice-blue overlay). It drifts and breathes
/// gently - a calm "floating in the sky" motion, never distracting.
/// The animation is wrapped in a RepaintBoundary so its 60 fps motion
/// repaints ONLY the cloud layer - the app bar / header around it (and
/// anything scrolling under it) never repaints because of the cloud.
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
    return RepaintBoundary(
      child: AnimatedBuilder(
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
      ),
    );
  }
}

/// Full brand lockup for headers, laid out EXACTLY like the brand
/// sample: the cloud on the LEFT + the "outlet" wordmark on the RIGHT,
/// vertically centered, cloud height = 0.90x the wordmark height and a
/// tight 0.18x gap (measured from the official sample artwork). Used
/// on the catalog home, godown, login and admin screens.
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
        SizedBox(width: height * 0.18),
        OutletLogo(height: height),
      ],
    );
  }
}
