import 'package:flutter/material.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../app_theme.dart';
import '../../data/image_store.dart';
import '../../models.dart';
import '../../state/catalog_provider.dart';
import '../../state/settings_provider.dart';
import '../../widgets/common.dart';
import 'add_product_screen.dart';
import 'category_dialogs.dart';
import 'edit_product_screen.dart';

/// Inventory follows the same clean hierarchy as the catalog:
///   Categories -> Subcategories -> Products.
/// Product photos are shown in their natural aspect ratios (16:9, 1:1,
/// 4:3 - a real photo gallery). Tap any product tile to manage it:
/// replace photo, mark in/out of stock or delete. Out-of-stock products
/// stay visible here with a red badge (they leave the customer catalog).
///
/// NEW categories and subcategories (name + thumbnail) can be added
/// RIGHT HERE at their level of the hierarchy - no need to visit the
/// godown Categories management page while uploading products.
class InventoryScreen extends StatefulWidget {
  const InventoryScreen({super.key});

  @override
  State<InventoryScreen> createState() => _InventoryScreenState();
}

class _InventoryScreenState extends State<InventoryScreen> {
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
    final title = sub?.name ?? cat?.name ?? 'Inventory';

    return Scaffold(
      appBar: AppBar(
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        leading: _categoryId == null
            ? null
            : IconButton(icon: const Icon(Icons.arrow_back), onPressed: _goUp),
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: AppColors.accent,
        foregroundColor: AppColors.onAccent,
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const AddProductScreen()),
        ),
        icon: const Icon(Icons.add, size: 30),
        label: const Text('Add Product', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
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
      // Empty inventory: the very first thing to create is a category,
      // so offer it right here instead of sending the vendor away.
      return _emptyAdd(
        icon: Icons.inventory_2_outlined,
        title: 'No products yet',
        subtitle:
            'Start by creating a category (name + photo).\nThen add a subcategory and upload products\nwith their photos and variant boxes.',
        label: 'Add Category',
        onTap: () => showAddCategoryDialog(context),
      );
    }
    if (_categoryId == null) return _categories(catalog);
    final cat = _cat(catalog.categories);
    if (cat == null) {
      // The open category was deleted on another device (sync): fall
      // back a level instead of crashing on a stale id.
      _scheduleReset(dropSub: false);
      return _categories(catalog);
    }
    if (_subcategoryId == null) return _subcategories(catalog, cat);
    final sub = _sub(catalog.subcategories);
    if (sub == null) {
      _scheduleReset(dropSub: true);
      return _subcategories(catalog, cat);
    }
    return _products(catalog, sub);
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

  // ---------------------------- Categories ----------------------------

  Widget _categories(CatalogProvider catalog) {
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
      // +1 tile at the top: add a NEW category from right here.
      itemCount: catalog.categories.length + 1,
      itemBuilder: (_, i) {
        if (i == 0) {
          return _addTile('Add Category', () => showAddCategoryDialog(context));
        }
        final c = catalog.categories[i - 1];
        return _navTile(
          catalog: catalog,
          aspect: kCategoryThumbAspect, // categories are always 16:9
          photoPath: c.photoPath,
          photoBase64: c.photoBase64,
          title: c.name,
          subtitle: '${catalog.subsOf(c.id).length} subcategories',
          onTap: () => setState(() => _categoryId = c.id),
        );
      },
    );
  }

  // --------------------------- Subcategories ---------------------------

  Widget _subcategories(CatalogProvider catalog, Category cat) {
    final subs = catalog.subsOf(cat.id);
    if (subs.isEmpty) {
      // No subcategory in this category yet: add the first one right
      // here (the parent category is pre-selected in the dialog).
      return _emptyAdd(
        icon: Icons.grid_view_outlined,
        title: 'No subcategories here',
        subtitle:
            'Add one now with a name and a square photo.\nProducts are uploaded inside a subcategory.',
        label: 'Add Subcategory',
        onTap: () => showAddSubcategoryDialog(context, initialCategoryId: cat.id),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
      // +1 tile at the top: add a NEW subcategory (inside this category).
      itemCount: subs.length + 1,
      itemBuilder: (_, i) {
        if (i == 0) {
          return _addTile(
            'Add Subcategory',
            () => showAddSubcategoryDialog(context, initialCategoryId: cat.id),
          );
        }
        final s = subs[i - 1];
        return _navTile(
          catalog: catalog,
          aspect: kSubcategoryThumbAspect, // subcategories are always 1:1
          photoPath: s.photoPath,
          photoBase64: s.photoBase64,
          title: s.name,
          subtitle: '${catalog.inventoryProductsOf(s.id).length} products',
          onTap: () => setState(() => _subcategoryId = s.id),
        );
      },
    );
  }

  /// Dashed-accent "Add ..." tile at the top of a list - same look as the
  /// Manage Categories screen so the add option feels native everywhere.
  Widget _addTile(String label, VoidCallback onTap) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.accent, width: 1.4),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: SizedBox(
            height: 58,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.add_circle, color: AppColors.accent, size: 28),
                const SizedBox(width: 10),
                Text(label, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.accent)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Empty level with a direct action button (add category / add
  /// subcategory) instead of a dead-end message.
  Widget _emptyAdd({
    required IconData icon,
    required String title,
    required String subtitle,
    required String label,
    required VoidCallback onTap,
  }) {
    return ListView(
      padding: const EdgeInsets.all(26),
      children: [
        const SizedBox(height: 54),
        Icon(icon, size: 64, color: AppColors.textDim),
        const SizedBox(height: 18),
        Text(
          title,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        Text(
          subtitle,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 15, color: AppColors.textDim, height: 1.4),
        ),
        const SizedBox(height: 26),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 22),
          child: FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.accent,
              foregroundColor: AppColors.onAccent,
              minimumSize: const Size.fromHeight(52),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            ),
            onPressed: onTap,
            icon: const Icon(Icons.add, size: 26),
            label: Text(label, style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800)),
          ),
        ),
      ],
    );
  }

  Widget _navTile({
    required CatalogProvider catalog,
    /// 16:9 for categories, 1:1 for subcategories - locked app-wide.
    required double aspect,
    String? photoPath,
    String? photoBase64,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border, width: 1.2),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Row(
              children: [
                RatioThumb(
                  photoPath: photoPath,
                  photoBase64: photoBase64,
                  aspect: aspect,
                  // Wide 16:9 category thumbs are a bit wider; square
                  // subcategory thumbs stay compact.
                  width: aspect > 1.5 ? 92 : 62,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                  ),
                ),
                const SizedBox(width: 8),
                Text(subtitle, style: const TextStyle(fontSize: 13.5, color: AppColors.textDim)),
                const SizedBox(width: 6),
                const Icon(Icons.chevron_right, color: AppColors.textDim),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ----------------------------- Products ------------------------------

  /// All products of this subcategory (including out-of-stock ones) as a
  /// natural-aspect photo gallery. Tap a tile to manage the product.
  Widget _products(CatalogProvider catalog, Subcategory sub) {
    final products = catalog.inventoryProductsOf(sub.id);
    if (products.isEmpty) {
      return const EmptyState(
        icon: Icons.image_outlined,
        title: 'No products here',
        subtitle: 'Tap "Add Product" to add the first photo\nwith its variant boxes.',
      );
    }
    return LayoutBuilder(
      builder: (context, cons) {
        final count = cons.maxWidth > 840 ? 3 : 2;
        return MasonryGridView.count(
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 100),
          crossAxisCount: count,
          mainAxisSpacing: 14,
          crossAxisSpacing: 14,
          itemCount: products.length,
          itemBuilder: (_, i) {
            final p = products[i];
            final out = p.stockOut || p.stockOutVariants.isNotEmpty;
            return NaturalGalleryCard(
              photoPath: p.photoPath,
              photoBase64: p.photoBase64,
              label: p.name,
              sublabel: p.variants.isNotEmpty ? '${p.variants.length} variants' : null,
              badge: out ? const OutOfStockBadge() : null,
              onTap: () => _manage(catalog, p),
            );
          },
        );
      },
    );
  }

  /// Management sheet for one product: replace photo, stock toggles,
  /// delete. (Prices appear only when "Show Price" is ON.)
  ///
  /// Smart stock logic:
  /// - SINGLE-VARIANT product: one red Out OF STOCK button that hides the
  ///   whole image from the catalog (pressing again restores it).
  /// - MULTI-VARIANT product (e.g. A + B in one photo): one red toggle row
  ///   PER VARIANT - marking "A" out of stock keeps the image visible in
  ///   the catalog with a red badge on A (customers can still order B).
  Future<void> _manage(CatalogProvider catalog, Product p) async {
    final showPrice = context.read<SettingsProvider>().showPrice;
    final labels = <String>{};
    for (final l in [...p.sizes, ...p.variants]) {
      if (l.isNotEmpty) labels.add(l);
    }
    final labelList = labels.toList();
    final multi = labelList.length > 1;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) {
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        p.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
                      ),
                    ),
                    if (p.stockOut) const OutOfStockBadge(),
                  ],
                ),
                if (showPrice && p.rate > 0) ...[
                  const SizedBox(height: 6),
                  Text(money(p.rate), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.accent)),
                ],
                const SizedBox(height: 18),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.accent,
                    foregroundColor: AppColors.onAccent,
                    minimumSize: const Size.fromHeight(54),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                  onPressed: () {
                    Navigator.pop(sheetContext);
                    Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => EditProductScreen(product: p)),
                    );
                  },
                  icon: const Icon(Icons.edit_outlined, size: 26),
                  label: const Text('Edit Product',
                      style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800)),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.text,
                    side: const BorderSide(color: AppColors.border, width: 1.4),
                    minimumSize: const Size.fromHeight(52),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                  onPressed: () async {
                    Navigator.pop(sheetContext);
                    await _replacePhoto(catalog, p);
                  },
                  icon: const Icon(Icons.photo_camera_outlined, size: 26),
                  label: const Text('Replace Photo', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                ),
                const SizedBox(height: 14),
                if (!multi) ...[
                  // ---- SINGLE-VARIANT: whole-product stock toggle ----
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: p.stockOut ? AppColors.ok : AppColors.danger,
                      side: BorderSide(color: p.stockOut ? AppColors.ok : AppColors.danger, width: 1.4),
                      minimumSize: const Size.fromHeight(52),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    ),
                    onPressed: () async {
                      Navigator.pop(sheetContext);
                      // Capture the TARGET state before the write: the
                      // provider mutates `p` in place, so reading
                      // p.stockOut after the await showed the NEW value
                      // and inverted the message.
                      final willBeOut = !p.stockOut;
                      await catalog.setStockOut(p, willBeOut);
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              willBeOut
                                  ? '${p.name} is now OUT OF STOCK - removed from the catalog'
                                  : '${p.name} is back in the catalog',
                            ),
                          ),
                        );
                      }
                    },
                    icon: Icon(p.stockOut ? Icons.check_circle_outline : Icons.block, size: 26),
                    label: Text(
                      p.stockOut ? 'Mark In Stock' : 'Mark Out of Stock',
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                    ),
                  ),
                ] else ...[
                  // ---- MULTI-VARIANT: one red toggle per variant ----
                  Padding(
                    padding: const EdgeInsets.only(left: 4, bottom: 8),
                    child: Text(
                      'VARIANT STOCK - a red variant keeps the photo in the catalog, only that variant becomes unorderable',
                      style: const TextStyle(fontSize: 13, color: AppColors.textDim, height: 1.35),
                    ),
                  ),
                  for (final label in labelList)
                    Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      decoration: BoxDecoration(
                        color: AppColors.surface2,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: p.variantStockOut(label) ? AppColors.danger : AppColors.border,
                          width: 1.3,
                        ),
                      ),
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
                                  fontSize: 17,
                                  fontWeight: FontWeight.w700,
                                  color: p.variantStockOut(label) ? AppColors.danger : AppColors.text,
                                ),
                              ),
                            ),
                          ),
                          TextButton.icon(
                            style: TextButton.styleFrom(
                              foregroundColor: p.variantStockOut(label) ? AppColors.ok : AppColors.danger,
                            ),
                            onPressed: () async {
                              Navigator.pop(sheetContext);
                              // Same inversion guard as the whole-product
                              // toggle: capture the TARGET state first.
                              final willBeOut = !p.variantStockOut(label);
                              await catalog.setVariantStockOut(p.id, label, willBeOut);
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      willBeOut
                                          ? '"$label" is now OUT OF STOCK - the photo stays in the catalog'
                                          : '"$label" is back IN STOCK - you can order it',
                                    ),
                                  ),
                                );
                              }
                            },
                            icon: Icon(
                              p.variantStockOut(label) ? Icons.check_circle_outline : Icons.block,
                              size: 24,
                            ),
                            label: Text(
                              p.variantStockOut(label) ? 'In Stock' : 'Out of Stock',
                              style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
                const SizedBox(height: 14),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.danger,
                    side: const BorderSide(color: AppColors.danger, width: 1.4),
                    minimumSize: const Size.fromHeight(52),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                  onPressed: () async {
                    Navigator.pop(sheetContext);
                    await _confirmDelete(catalog, p);
                  },
                  icon: const Icon(Icons.delete_outline, size: 26),
                  label: const Text('Delete', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _replacePhoto(CatalogProvider catalog, Product p) async {
    try {
      final picked = await ImagePicker().pickImage(source: ImageSource.gallery);
      if (picked == null) return;
      final imported = await ImageStore.import(picked.path);
      await catalog.replaceProductPhoto(p, imported.relPath, imported.base64);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Photo replaced')));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open the gallery. Try again.')),
        );
      }
    }
  }

  Future<void> _confirmDelete(CatalogProvider catalog, Product p) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text('Delete "${p.name}"?'),
        content: const Text(
          'It will be removed from the catalog on all devices.\n\nYou can restore it from Recently Deleted for 30 days.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger, foregroundColor: Colors.black),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await catalog.deleteProduct(p);
    }
  }
}
