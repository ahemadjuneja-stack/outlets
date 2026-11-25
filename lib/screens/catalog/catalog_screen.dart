import 'package:flutter/material.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:provider/provider.dart';

import '../../models.dart';
import '../../state/catalog_provider.dart';
import '../../widgets/common.dart';
import '../settings_screen.dart';
import 'product_detail_screen.dart';

/// Catalog tab - photo-first gallery in 3 levels. Category and
/// subcategory names sit BELOW their thumbnails (clean photos):
///   Level 1: Categories      (9:5 clean thumbnails)
///   Level 2: Subcategories   (1:1 clean thumbnails)
///   Level 3: Products        (natural-ratio gallery) -> swipe gallery
class CatalogScreen extends StatefulWidget {
  const CatalogScreen({super.key});

  @override
  State<CatalogScreen> createState() => _CatalogScreenState();
}

class _CatalogScreenState extends State<CatalogScreen> {
  String? _categoryId;
  String? _subcategoryId;

  void _goUp() {
    setState(() {
      if (_subcategoryId != null) {
        _subcategoryId = null;
      } else {
        _categoryId = null;
      }
    });
  }

  Category? _cat(List<Category> list) {
    for (final c in list) {
      if (c.id == _categoryId) return c;
    }
    return null;
  }

  Subcategory? _sub(List<Subcategory> list) {
    for (final s in list) {
      if (s.id == _subcategoryId) return s;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final catalog = context.watch<CatalogProvider>();
    final cat = _cat(catalog.categories);
    final sub = _sub(catalog.subcategories);

    final title = sub?.name ?? cat?.name ?? 'OUTLET';

    return Scaffold(
      appBar: AppBar(
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        leading: _categoryId == null
            ? null
            : IconButton(icon: const Icon(Icons.arrow_back), onPressed: _goUp),
        actions: [
          const SyncPill(),
          // Small Settings button (Show Price / Show Godown toggles).
          IconButton(
            tooltip: 'Settings',
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const SettingsScreen()),
            ),
          ),
          const SizedBox(width: 2),
          const CartButton(),
        ],
      ),
      body: PopScope<Object?>(
        canPop: _categoryId == null,
        onPopInvokedWithResult: (didPop, result) {
          if (!didPop) _goUp();
        },
        child: _body(catalog),
      ),
    );
  }

  Widget _body(CatalogProvider catalog) {
    if (catalog.categories.isEmpty) {
      return const EmptyState(
        icon: Icons.storefront_outlined,
        title: 'Catalog is empty',
        subtitle: 'Open the Godown tab below, add Categories and Products,\nthen take orders here.',
      );
    }
    if (_categoryId == null) return _level1(catalog);
    final cat = _cat(catalog.categories)!;
    if (_subcategoryId == null) return _level2(catalog, cat);
    return _level3(catalog, _sub(catalog.subcategories)!);
  }

  // ------------------------------ Level 1 ------------------------------

  Widget _level1(CatalogProvider catalog) {
    return _grid(
      items: catalog.categories,
      photoAspect: 9 / 5, // 9:5 category thumbnails
      narrowCount: 2,
      wideCount: 3,
      builder: (c) => ThumbCard(
        photoPath: c.photoPath,
        photoBase64: c.photoBase64,
        label: c.name,
        onTap: () => setState(() => _categoryId = c.id),
      ),
    );
  }

  // ------------------------------ Level 2 ------------------------------

  Widget _level2(CatalogProvider catalog, Category cat) {
    final subs = catalog.subsOf(cat.id);
    if (subs.isEmpty) {
      return const EmptyState(
        icon: Icons.grid_view_outlined,
        title: 'No subcategories yet',
        subtitle: 'Add subcategories from the Godown tab.',
      );
    }
    return _grid(
      items: subs,
      photoAspect: 1 / 1, // 1:1 square subcategory thumbnails
      narrowCount: 2, // bigger thumbnails
      wideCount: 3,
      builder: (s) => ThumbCard(
        photoPath: s.photoPath,
        photoBase64: s.photoBase64,
        label: s.name,
        onTap: () => setState(() => _subcategoryId = s.id),
      ),
    );
  }

  // ------------------------------ Level 3 ------------------------------

  /// Products: bigger photo-gallery tiles in their NATURAL aspect ratios
  /// (16:9, 1:1, 4:3 - whatever each photo is). The full image is always
  /// visible; tapping opens the swipeable detail view with the variant
  /// rows.
  Widget _level3(CatalogProvider catalog, Subcategory sub) {
    final products = catalog.catalogProductsOf(sub.id);
    if (products.isEmpty) {
      return const EmptyState(
        icon: Icons.image_outlined,
        title: 'No products here',
        subtitle: 'Products may be out of stock or not added yet.\nManage them from the Godown tab.',
      );
    }
    return LayoutBuilder(
      builder: (context, cons) {
        final count = cons.maxWidth > 840 ? 3 : 2;
        return MasonryGridView.count(
          padding: const EdgeInsets.all(14),
          crossAxisCount: count,
          mainAxisSpacing: 14,
          crossAxisSpacing: 14,
          itemCount: products.length,
          itemBuilder: (_, i) {
            final p = products[i];
            return NaturalGalleryCard(
              photoPath: p.photoPath,
              photoBase64: p.photoBase64,
              label: p.name,
              sublabel: p.variants.isNotEmpty ? '${p.variants.length} variants' : null,
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => ProductDetailScreen(
                      products: products,
                      initialIndex: i,
                      title: sub.name,
                    ),
                  ),
                );
              },
            );
          },
        );
      },
    );
  }

  // ------------------------------ grid --------------------------------

  /// Grid of photo tiles whose name bar sits BELOW the photo (clean
  /// thumbnails - no text on the image). The tile ratio is computed from
  /// the photo aspect + the fixed label bar height so the photo is shown
  /// completely without cropping.
  Widget _grid<T>({
    required List<T> items,
    required double photoAspect,
    required int narrowCount,
    required int wideCount,
    required Widget Function(T) builder,
  }) {
    const labelHeight = 40.0; // the name bar below each thumbnail
    const gap = 14.0;
    const padding = 14.0;
    return LayoutBuilder(
      builder: (context, cons) {
        final count = cons.maxWidth > 840 ? wideCount : narrowCount;
        final tileW =
            (cons.maxWidth - 2 * padding - gap * (count - 1)) / count;
        final tileH = tileW / photoAspect + labelHeight;
        return GridView.builder(
          padding: const EdgeInsets.all(padding),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: count,
            childAspectRatio: tileW / tileH,
            mainAxisSpacing: gap,
            crossAxisSpacing: gap,
          ),
          itemCount: items.length,
          itemBuilder: (_, i) => builder(items[i]),
        );
      },
    );
  }
}
