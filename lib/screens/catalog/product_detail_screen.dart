import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app_theme.dart';
import '../../models.dart';
import '../../state/cart_provider.dart';
import '../../state/settings_provider.dart';
import '../../widgets/common.dart';

const double _kDoubleTapZoom = 2.6;
const Duration _kZoomDuration = Duration(milliseconds: 220);

/// Left-right swipe gallery of the product photos in a subcategory
/// (dFolio style: clean photo view, nothing covering the photo).
///
/// - The photo fits ANY aspect ratio inside its area (BoxFit.contain),
///   never touching or overlapping the panel, borders or buttons.
/// - Double-tap zooms into the photo; smooth horizontal swiping between
///   photos.
/// - Below the photo: ONE flexible variant list (labels the vendor typed -
///   MIX, A, B, C, 1kg, Black, Red...). Every row has its own direct
///   - / + controls which add, update or remove that exact variant in the
///   Cart immediately. No separate Add to Cart button is needed.
class ProductDetailScreen extends StatefulWidget {
  final List<Product> products;
  final int initialIndex;
  final String title;

  const ProductDetailScreen({
    super.key,
    required this.products,
    required this.initialIndex,
    required this.title,
  });

  @override
  State<ProductDetailScreen> createState() => _ProductDetailScreenState();
}

class _ProductDetailScreenState extends State<ProductDetailScreen> {
  late final PageController _controller;
  int _index = 0;
  final Map<int, TransformationController> _zoomControllers = {};

  @override
  void initState() {
    super.initState();
    _index = widget.initialIndex.clamp(0, widget.products.length - 1).toInt();
    _controller = PageController(initialPage: _index);
  }

  @override
  void dispose() {
    _controller.dispose();
    for (final c in _zoomControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  /// All custom labels of a product in one clean list (old size labels and
  /// free-text variants merged, duplicates removed, order kept).
  List<String> _labelsOf(Product p) {
    final seen = <String>{};
    final labels = <String>[];
    for (final l in [...p.sizes, ...p.variants]) {
      if (l.isNotEmpty && seen.add(l)) labels.add(l);
    }
    return labels;
  }

  void _onPlus(Product p, String label) {
    final cart = context.read<CartProvider>();
    // Default (minimum) quantity: the FIRST "+" tap adds the whole default
    // quantity at once (e.g. 3 pieces); afterwards "+" / "-" step by 1.
    final current = cart.qtyOf(p.id, label);
    final step = current == 0 ? p.defaultQtyOf(label) : 1;
    context.read<CartProvider>().add(CartItem(
          productId: p.id,
          name: p.name,
          rate: p.rate,
          size: '',
          variant: label,
          qty: step,
          photoBase64: p.photoBase64,
        ));
  }

  void _onMinus(Product p, String label) {
    context.read<CartProvider>().decrementFor(p.id, label);
  }

  @override
  Widget build(BuildContext context) {
    final products = widget.products;
    final p = products[_index];

    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        title: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: const [CartButton()],
      ),
      body: Column(
        children: [
          Expanded(
            child: PageView.builder(
              controller: _controller,
              itemCount: products.length,
              onPageChanged: (i) {
                // Reset the zoom of the page we are leaving.
                _zoomControllers[_index]?.value = Matrix4.identity();
                setState(() => _index = i);
              },
              itemBuilder: (_, i) => _photoPage(products[i], i),
            ),
          ),
          _panel(p),
        ],
      ),
    );
  }

  Widget _photoPage(Product p, int i) {
    final controller =
        _zoomControllers.putIfAbsent(i, TransformationController.new);
    return Container(
      color: AppColors.photoBg,
      // Clip so a zoomed/panned photo can never bleed onto other pages,
      // the panel or the app borders.
      child: ClipRect(
        child: _ZoomableImage(
          controller: controller,
          child: SyncedImage(
            photoPath: p.photoPath,
            photoBase64: p.photoBase64,
            // contain = ANY aspect ratio fits inside the area without
            // touching the borders or the panel below.
            fit: BoxFit.contain,
          ),
        ),
      ),
    );
  }

  Widget _panel(Product p) {
    final showPrice = context.watch<SettingsProvider>().showPrice;
    final labels = _labelsOf(p);

    return Container(
      decoration: const BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(top: BorderSide(color: AppColors.border, width: 1.2)),
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: Text(
                      p.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
                    ),
                  ),
                  if (showPrice) ...[
                    const SizedBox(width: 12),
                    Text(
                      money(p.rate),
                      style: const TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w900,
                        color: AppColors.accent,
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 14),
              if (labels.isEmpty)
                // Product without variants: one clean row so it can still
                // be added to the cart directly.
                _VariantRow(
                  label: p.name,
                  qty: context.watch<CartProvider>().qtyOf(p.id, ''),
                  onPlus: () => _onPlus(p, ''),
                  onMinus: () => _onMinus(p, ''),
                )
              else
                for (final label in labels)
                  _VariantRow(
                    label: label,
                    qty: context.watch<CartProvider>().qtyOf(p.id, label),
                    outOfStock: p.variantStockOut(label),
                    onPlus: () => _onPlus(p, label),
                    onMinus: () => _onMinus(p, label),
                  ),
              const SizedBox(height: 4),
            ],
          ),
        ),
      ),
    );
  }
}

/// One flexible variant row: custom label on the left, direct - qty +
/// cart controls on the right. Tapping + adds the default quantity of
/// that exact variant to the cart immediately (then steps of 1); tapping -
/// reduces (and removes at 0). A variant marked out of stock shows a red
/// "Out of Stock" chip instead of the controls.
class _VariantRow extends StatelessWidget {
  final String label;
  final int qty;
  final bool outOfStock;
  final VoidCallback onPlus;
  final VoidCallback onMinus;

  const _VariantRow({
    required this.label,
    required this.qty,
    required this.onPlus,
    required this.onMinus,
    this.outOfStock = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: AppColors.surface2,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: outOfStock
              ? AppColors.danger
              : qty > 0
                  ? AppColors.accent
                  : AppColors.border,
          width: 1.3,
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(left: 14),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 17.5,
                  fontWeight: FontWeight.w700,
                  color: outOfStock ? AppColors.danger : AppColors.text,
                ),
              ),
            ),
          ),
          if (outOfStock)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: AppColors.danger,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: const Text(
                  'Out of Stock',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: Colors.black),
                ),
              ),
            )
          else ...[
            _ctrl(Icons.remove, onMinus),
            SizedBox(
              width: 44,
              child: Text(
                '$qty',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w800,
                  color: qty > 0 ? AppColors.accent : AppColors.textDim,
                ),
              ),
            ),
            _ctrl(Icons.add, onPlus),
          ],
        ],
      ),
    );
  }

  Widget _ctrl(IconData icon, VoidCallback onTap) {
    return SizedBox(
      width: 52,
      height: 48,
      child: IconButton(
        padding: EdgeInsets.zero,
        onPressed: onTap,
        icon: Icon(icon, size: 30, color: AppColors.accent),
      ),
    );
  }
}

/// Photo that fits ANY aspect ratio (BoxFit.contain, never clipped or
/// overlapped) with SMOOTH animated double-tap zoom and pinch-to-zoom.
/// Pinch works at any scale; while at exactly 1x the pan recognizers stay
/// disabled so horizontal swiping between photos remains perfectly smooth,
/// and once zoomed in the photo can be panned and pinched freely.
class _ZoomableImage extends StatefulWidget {
  final Widget child;
  final TransformationController controller;

  const _ZoomableImage({required this.child, required this.controller});

  @override
  State<_ZoomableImage> createState() => _ZoomableImageState();
}

class _ZoomableImageState extends State<_ZoomableImage>
    with SingleTickerProviderStateMixin {
  TapDownDetails? _lastDoubleTap;
  bool _zoomed = false;
  AnimationController? _anim;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_syncZoomState);
  }

  @override
  void dispose() {
    _anim?.dispose();
    widget.controller.removeListener(_syncZoomState);
    super.dispose();
  }

  void _syncZoomState() {
    final z = widget.controller.value.getMaxScaleOnAxis() > 1.01;
    if (z != _zoomed && mounted) setState(() => _zoomed = z);
  }

  Matrix4 _matrixFor(Offset pos, double scale) => Matrix4.identity()
    ..translate(-pos.dx * (scale - 1), -pos.dy * (scale - 1))
    ..scale(scale);

  /// Smoothly animates between two zoom matrices (double-tap in/out) by
  /// interpolating the matrix entries with an ease-out curve.
  void _animateTo(Matrix4 target) {
    _anim?.dispose();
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
    _animateTo(_matrixFor(pos, _kDoubleTapZoom));
  }

  @override
  Widget build(BuildContext context) {
    return InteractiveViewer(
      transformationController: widget.controller,
      minScale: 1.0,
      maxScale: 5.0,
      // Pan disabled at 1x so single-finger swipes flow to the PageView;
      // pinch-to-zoom is always enabled.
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
