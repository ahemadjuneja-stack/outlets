import 'package:flutter/material.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:provider/provider.dart';

import '../../app_theme.dart';
import '../../models.dart';
import '../../state/catalog_provider.dart';
import '../../widgets/common.dart';
import '../settings_screen.dart';
import 'product_detail_screen.dart';
import 'product_search_screen.dart';

/// Catalog tab - Pinterest-style photo grid.
///   Level 1: Categories      (16:9 wide tiles with a name label)
///   Level 2: Subcategories   (1:1 square tiles with a name label)
///   Level 3: Products        (pure image tiles, NO name, natural ratio)
///     -> swipe gallery
/// Customers navigate by photo; category/subcategory names stay visible
/// so they know what they are tapping into.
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
        // Brand logo on the catalog home; the current category/
        // subcategory name once the user is inside a level.
        title: _categoryId == null
            ? const BrandMark(height: 30)
            : Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        leading: _categoryId == null
            ? null
            : IconButton(icon: const Icon(Icons.arrow_back), onPressed: _goUp),
        actions: [
          const SyncPill(),
          IconButton(
            tooltip: 'Search products',
            icon: const Icon(Icons.search),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const ProductSearchScreen()),
            ),
          ),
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
    final cat = _cat(catalog.categories);
    if (cat == null) {
      // The open category was deleted on another device (sync): fall
      // back a level instead of crashing on a stale id.
      _scheduleReset(dropSub: false);
      return _level1(catalog);
    }
    if (_subcategoryId == null) return _level2(catalog, cat);
    final sub = _sub(catalog.subcategories);
    if (sub == null) {
      // Same guard for a deleted subcategory.
      _scheduleReset(dropSub: true);
      return _level2(catalog, cat);
    }
    return _level3(catalog, sub);
  }

  /// Clears a stale (deleted-via-sync) level after the current frame.
  void _scheduleReset({required bool dropSub}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() {
        if (dropSub) {
          _subcategoryId = null;
        } else {
          _categoryId = null;
          _subcategoryId = null;
        }
      });
    });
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
          aspect: kCategoryThumbAspect, // categories are always 16:9
          label: c.name,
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
          aspect: kSubcategoryThumbAspect, // subcategories are always 1:1
          label: s.name,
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
        // Products: NO label - pure photo tile (name only in the detail view).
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

/// An image tile: photo at its natural aspect ratio, rounded corners.
/// [label] (category / subcategory name) renders as a small white title on
/// a soft dark gradient at the bottom of the photo; product tiles pass no
/// label and stay completely clean.
class _ImageTile extends StatelessWidget {
  final String? photoPath;
  final String? photoBase64;
  /// Fixed tile ratio (1.0 or 16/9); null = natural photo ratio.
  final double? aspect;
  final String? label;
  final VoidCallback? onTap;

  const _ImageTile({
    this.photoPath,
    this.photoBase64,
    this.aspect,
    this.label,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final photo = NaturalPhoto(
      photoPath: photoPath,
      photoBase64: photoBase64,
      fixedAspect: aspect,
      fit: BoxFit.cover,
    );
    return Material(
      color: AppColors.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: AppColors.border, width: 1.2),
      ),
      child: InkWell(
        onTap: onTap,
        child: label == null
            ? photo
            : Stack(
                children: [
                  photo, // non-positioned child sizes the Stack
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Colors.black.withOpacity(0.0),
                            Colors.black.withOpacity(0.55),
                          ],
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(10, 26, 10, 8),
                        child: Text(
                          label!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0.2,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
