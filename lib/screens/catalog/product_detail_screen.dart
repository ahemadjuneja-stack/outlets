import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app_theme.dart';
import '../../models.dart';
import '../../state/cart_provider.dart';
import '../../widgets/common.dart';

class _ProductSel {
  String? size;
  String? variant;
  int qty = 1;

  _ProductSel(Product p) {
    if (p.sizes.isNotEmpty) size = p.sizes.first;
    if (p.variants.isNotEmpty) variant = p.variants.first;
  }
}

/// Left-right swipe gallery of the product photos in a subcategory
/// (dFolio style: clean photo view, no text clutter over the photo).
/// Below the photo: rate, custom sizes, custom variants, quantity and a
/// big Add to Cart button.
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
  final Map<String, _ProductSel> _sel = {};

  @override
  void initState() {
    super.initState();
    _index = widget.initialIndex.clamp(0, widget.products.length - 1).toInt();
    _controller = PageController(initialPage: _index);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  _ProductSel _selFor(Product p) => _sel.putIfAbsent(p.id, () => _ProductSel(p));

  void _addToCart(Product p) {
    final s = _selFor(p);
    context.read<CartProvider>().add(CartItem(
          productId: p.id,
          name: p.name,
          rate: p.rate,
          size: p.sizes.isEmpty ? '' : (s.size ?? ''),
          variant: p.variants.isEmpty ? '' : (s.variant ?? ''),
          qty: s.qty,
          photoBase64: p.photoBase64,
        ));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('${p.name} added to cart')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final products = widget.products;
    final p = products[_index];
    final s = _selFor(p);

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
              onPageChanged: (i) => setState(() => _index = i),
              itemBuilder: (_, i) => _photoPage(products[i], i),
            ),
          ),
          _panel(p, s),
        ],
      ),
    );
  }

  Widget _photoPage(Product p, int i) {
    return Stack(
      fit: StackFit.expand,
      children: [
        Container(
          color: AppColors.photoBg,
          child: Center(
            child: SyncedImage(
              photoPath: p.photoPath,
              photoBase64: p.photoBase64,
              fit: BoxFit.contain,
            ),
          ),
        ),
        Positioned(
          top: 12,
          right: 16,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: AppColors.barOverlay,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.border, width: 1),
            ),
            child: Text(
              '${i + 1} / ${widget.products.length}',
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.textDim),
            ),
          ),
        ),
      ],
    );
  }

  Widget _panel(Product p, _ProductSel s) {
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
              ),
              if (p.sizes.isNotEmpty) ...[
                const SizedBox(height: 14),
                _chipRow('SIZE', p.sizes, s.size, (v) => setState(() => s.size = v)),
              ],
              if (p.variants.isNotEmpty) ...[
                const SizedBox(height: 14),
                _chipRow('VARIANT', p.variants, s.variant, (v) => setState(() => s.variant = v)),
              ],
              const SizedBox(height: 18),
              Row(
                children: [
                  QtyStepper(
                    value: s.qty,
                    onChanged: (q) => setState(() => s.qty = q),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () => _addToCart(p),
                      icon: const Icon(Icons.add_shopping_cart),
                      label: const Text('Add to Cart'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _chipRow(
    String label,
    List<String> options,
    String? current,
    ValueChanged<String> onPick,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w800,
            letterSpacing: 1,
            color: AppColors.textDim,
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            for (final o in options)
              ChoiceChip(
                label: Text(
                  o,
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: current == o ? FontWeight.w800 : FontWeight.w500,
                    color: current == o ? AppColors.onAccent : AppColors.text,
                  ),
                ),
                selected: current == o,
                onSelected: (_) => onPick(o),
                showCheckmark: false,
                selectedColor: AppColors.accent,
                backgroundColor: AppColors.surface2,
                side: BorderSide(
                  color: current == o ? AppColors.accent : AppColors.border,
                  width: 1.2,
                ),
                labelPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              ),
          ],
        ),
      ],
    );
  }
}
