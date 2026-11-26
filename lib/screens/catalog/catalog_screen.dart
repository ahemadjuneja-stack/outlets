import 'package:flutter/material.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:provider/provider.dart';

import '../../app_theme.dart';
import '../../models.dart';
import '../../state/catalog_provider.dart';
import '../../widgets/common.dart';
import '../settings_screen.dart';
import 'product_detail_screen.dart';

/// Catalog tab - Pinterest-style: ONLY PHOTOS, no text on any tile.
///   Level 1: Categories      (natural-ratio image tiles)
///   Level 2: Subcategories   (natural-ratio image tiles)
///   Level 3: Products        (natural-ratio image tiles) -> swipe gallery
/// Where you are is shown in the app bar title; tiles themselves carry
/// no labels - the photos ARE the interface.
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
    final items = catalog.categories;
    return _masonry(
      itemCount: items.length,
      tile: (i) {
        final c = items[i];
        return _ImageTile(
          photoPath: c.photoPath,
          photoBase64: c.photoBase64,
          onTap: () => setState(() => _categoryId = c.id),
        );
      },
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
    return _masonry(
      itemCount: subs.length,
      tile: (i) {
        final s = subs[i];
        return _ImageTile(
          photoPath: s.photoPath,
          photoBase64: s.photoBase64,
          onTap: () => setState(() => _subcategoryId = s.id),
        );
      },
    );
  }

  // ------------------------------ Level 3 ------------------------------

  /// Products: Pinterest-style image-only tiles in their NATURAL aspect
  /// ratios (16:9, 1:1, 4:3 - whatever each photo is). Tapping a tile
  /// opens the swipeable detail view with the variant rows.
  Widget _level3(CatalogProvider catalog, Subcategory sub) {
    final products = catalog.catalogProductsOf(sub.id);
    if (products.isEmpty) {
      return const EmptyState(
        icon: Icons.image_outlined,
        title: 'No products here',
        subtitle: 'Products may be out of stock or not added yet.\nManage them from the Godown tab.',
      );
    }
    return _masonry(
      itemCount: products.length,
      tile: (i) {
        final p = products[i];
        return _ImageTile(
          photoPath: p.photoPath,
          photoBase64: p.photoBase64,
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
  }

  // ------------------------------ grid --------------------------------

  /// Pinterest-style masonry: every tile is as wide as its column and as
  /// tall as its photo needs (natural ratio) - nothing is cropped and no
  /// text is shown, just clean photos.
  Widget _masonry({required int itemCount, required Widget Function(int) tile}) {
    return LayoutBuilder(
      builder: (context, cons) {
        final count = cons.maxWidth > 840 ? 3 : 2;
        return MasonryGridView.count(
          padding: const EdgeInsets.all(12),
          crossAxisCount: count,
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          itemCount: itemCount,
          itemBuilder: (context, i) => tile(i),
        );
      },
    );
  }
}

/// A pure image tile: photo at its natural aspect ratio, rounded corners,
/// no label, no badge - tapping it triggers [onTap].
class _ImageTile extends StatelessWidget {
  final String? photoPath;
  final String? photoBase64;
  final VoidCallback? onTap;

  const _ImageTile({this.photoPath, this.photoBase64, this.onTap});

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
        child: NaturalPhoto(
          photoPath: photoPath,
          photoBase64: photoBase64,
          fit: BoxFit.cover,
        ),
      ),
    );
  }
}
