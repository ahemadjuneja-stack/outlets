import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app_theme.dart';
import '../../models.dart';
import '../../state/cart_provider.dart';
import '../../state/settings_provider.dart';
import '../../widgets/common.dart';

/// Left-right swipe gallery of the product photos in a subcategory
/// (dFolio style: clean photo view, nothing covering the photo).
///
/// - The photo fits ANY aspect ratio inside its area (BoxFit.contain),
///   never touching or overlapping the panel, borders or buttons.
/// - Double-tap zooms into the photo; while zoomed the photo stays
///   LOCKED on its page - the neighbouring image can never slide in
///   until the user zooms back out.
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

  /// True while the CURRENTLY visible photo is zoomed in: the page swipe
  /// is frozen so a zoomed photo can never slide away and let the side
  /// image in (it unlocks as soon as the user zooms back out).
  bool _viewerLocked = false;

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
    // Default (minimum) quantity: the FIRST "+" tap adds the whole default
    // quantity at once (e.g. 3 pieces); afterwards "+" steps by 1.
    // The provider serialises every write AND re-reads the stored row,
    // so rapid double-taps give default + 1 - never a duplicate row and
    // never default + default.
    final current = context.read<CartProvider>().qtyOf(p.id, label);
    final step = current == 0 ? p.defaultQtyOf(label) : 1;
    context.read<CartProvider>().add(CartItem(
          productId: p.id,
          name: p.name,
          rate: p.rate,
          size: '',
          variant: label,
          qty: step,
          // The FILE is the photo source; base64 is only loaded later
          // for the Firestore push, one line item at a time.
          photoPath: p.photoPath,
        ));
  }

  void _onMinus(Product p, String label) {
    context.read<CartProvider>().decrementFor(p.id, label);
  }

  @override
  Widget build(BuildContext context) {
    final products = widget.products;
    final p = products[_index];
    // Decode photos at ~screen resolution instead of full size (12MP
    // photos decode instantly - the #1 cause of swipe stutter).
    final cacheW =
        (MediaQuery.of(context).size.width * MediaQuery.of(context).devicePixelRatio).round();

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
              // Frozen while the visible photo is zoomed (lock fix).
              physics: _viewerLocked
                  ? const NeverScrollableScrollPhysics()
                  : const PageScrollPhysics(),
              // Pre-builds the NEIGHBOUR pages so their photos are already
              // decoded and painted when the swipe starts - buttery smooth.
              allowImplicitScrolling: true,
              itemCount: products.length,
              onPageChanged: (i) {
                // Reset the zoom of the page we are leaving.
                _zoomControllers[_index]?.value = Matrix4.identity();
                setState(() {
                  _index = i;
                  _viewerLocked = false;
                });
              },
              itemBuilder: (_, i) => _photoPage(products[i], i, cacheW),
            ),
          ),
          // Bounded panel: Flexible keeps the photo area alive even when
          // a product has MANY variant rows (the panel used to grow
          // unbounded and squeeze the photo to zero -> overflow stripes).
          Flexible(
            fit: FlexFit.loose,
            child: _panel(p),
          ),
        ],
      ),
    );
  }

  Widget _photoPage(Product p, int i, int cacheW) {
    final controller =
        _zoomControllers.putIfAbsent(i, TransformationController.new);
    return RepaintBoundary(
      // Its own repaint layer: swiping never re-rasterizes the other pages.
      child: Container(
        color: AppColors.photoBg,
        // Clip so a zoomed/panned photo can never bleed onto other pages,
        // the panel or the app borders.
        child: ClipRect(
          child: ZoomablePhoto(
            controller: controller,
            // Only the page the user is LOOKING AT may freeze the swipe.
            onLockChanged: i == _index
                ? (locked) {
                    if (mounted && _viewerLocked != locked) {
                      setState(() => _viewerLocked = locked);
                    }
                  }
                : null,
            child: SyncedImage(
              photoPath: p.photoPath,
              photoBase64: p.photoBase64,
              // contain = ANY aspect ratio fits inside the area without
              // touching the borders or the panel below.
              fit: BoxFit.contain,
              cacheWidth: cacheW,
            ),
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
