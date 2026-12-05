import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app_theme.dart';
import '../../models.dart';
import '../../state/catalog_provider.dart';
import '../../state/settings_provider.dart';
import '../../widgets/common.dart';
import 'product_detail_screen.dart';

/// Global product search across every category/subcategory.
/// Matches the product name, its variant labels and the subcategory name.
class ProductSearchScreen extends StatefulWidget {
  const ProductSearchScreen({super.key});

  @override
  State<ProductSearchScreen> createState() => _ProductSearchScreenState();
}

class _ProductSearchScreenState extends State<ProductSearchScreen> {
  final _query = TextEditingController();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  List<Product> _results(CatalogProvider catalog) {
    final q = _query.text.trim().toLowerCase();
    if (q.isEmpty) return const [];
    return catalog.products.where((p) {
      if (p.stockOut) return false; // out-of-stock is not orderable
      if (p.name.toLowerCase().contains(q)) return true;
      for (final v in [...p.sizes, ...p.variants]) {
        if (v.toLowerCase().contains(q)) return true;
      }
      final sub = catalog.subcategoryName(p.subcategoryId).toLowerCase();
      final cat = catalog.categoryNameOfSub(p.subcategoryId).toLowerCase();
      return sub.contains(q) || cat.contains(q);
    }).toList();
  }

  void _open(List<Product> results, int index) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ProductDetailScreen(
          products: results,
          initialIndex: index,
          title: 'Search',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final catalog = context.watch<CatalogProvider>();
    final showPrice = context.watch<SettingsProvider>().showPrice;
    final results = _results(catalog);
    final q = _query.text.trim();

    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        title: TextField(
          controller: _query,
          autofocus: true,
          textInputAction: TextInputAction.search,
          style: const TextStyle(fontSize: 17),
          decoration: InputDecoration(
            hintText: 'Product ya variant dhundo...',
            border: InputBorder.none,
            suffixIcon: q.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Clear',
                    icon: const Icon(Icons.close),
                    onPressed: () {
                      _query.clear();
                      setState(() {});
                    },
                  ),
          ),
          onChanged: (_) => setState(() {}),
        ),
      ),
      body: q.isEmpty
          ? const EmptyState(
              icon: Icons.search,
              title: 'Product dhundo',
              subtitle: 'Product ka naam, variant (Red, 1kg...) ya\nsubcategory likhna shuru karo.',
            )
          : results.isEmpty
              ? const EmptyState(
                  icon: Icons.search_off,
                  title: 'Kuch nahi mila',
                  subtitle: 'Doosra naam ya variant try karo.',
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(14),
                  itemCount: results.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (_, i) => _tile(results, i, showPrice),
                ),
    );
  }

  Widget _tile(List<Product> results, int i, bool showPrice) {
    final p = results[i];
    final catalog = context.read<CatalogProvider>();
    final sub = catalog.subcategoryName(p.subcategoryId);
    final cat = catalog.categoryNameOfSub(p.subcategoryId);
    final place = [cat, sub].where((e) => e.isNotEmpty).join(' / ');
    return Material(
      color: AppColors.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: AppColors.border, width: 1.2),
      ),
      child: InkWell(
        onTap: () => _open(results, i),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: SizedBox(
                  width: 64,
                  height: 64,
                  child: SyncedImage(
                    photoPath: p.photoPath,
                    photoBase64: p.photoBase64,
                    width: 64,
                    height: 64,
                    cacheWidth: 128,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      p.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                    ),
                    if (place.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        place,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13, color: AppColors.textDim),
                      ),
                    ],
                  ],
                ),
              ),
              if (showPrice && p.rate > 0) ...[
                const SizedBox(width: 8),
                Text(
                  money(p.rate),
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.accent),
                ),
              ],
              const Icon(Icons.chevron_right, color: AppColors.textDim),
            ],
          ),
        ),
      ),
    );
  }
}
