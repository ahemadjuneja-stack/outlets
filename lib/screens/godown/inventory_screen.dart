import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app_theme.dart';
import '../../models.dart';
import '../../state/catalog_provider.dart';
import '../../state/settings_provider.dart';
import '../../widgets/common.dart';
import 'add_product_screen.dart';

/// Inventory: add products, mark out-of-stock (removes them from the
/// active catalog immediately on every device) and delete products
/// (recoverable for 30 days from Recently Deleted).
class InventoryScreen extends StatefulWidget {
  const InventoryScreen({super.key});

  @override
  State<InventoryScreen> createState() => _InventoryScreenState();
}

class _InventoryScreenState extends State<InventoryScreen> {
  @override
  Widget build(BuildContext context) {
    final catalog = context.watch<CatalogProvider>();
    final products = catalog.inventoryProducts;

    return Scaffold(
      appBar: AppBar(title: const Text('Inventory')),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: AppColors.accent,
        foregroundColor: AppColors.onAccent,
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const AddProductScreen()),
        ),
        icon: const Icon(Icons.add, size: 30),
        label: const Text('Add Product', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
      ),
      body: products.isEmpty
          ? const EmptyState(
              icon: Icons.inventory_2_outlined,
              title: 'No products yet',
              subtitle: 'Tap "Add Product" to create your first product\nwith a photo and flexible variant labels.',
            )
          : ListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
              itemCount: products.length,
              itemBuilder: (_, i) => _tile(catalog, products[i]),
            ),
    );
  }

  Widget _tile(CatalogProvider catalog, Product p) {
    final showPrice = context.watch<SettingsProvider>().showPrice;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border, width: 1.2),
      ),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: SizedBox(
              width: 70,
              height: 70,
              child: SyncedImage(photoPath: p.photoPath, photoBase64: p.photoBase64),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  p.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 3),
                Text(
                  catalog.subcategoryName(p.subcategoryId),
                  style: const TextStyle(fontSize: 13, color: AppColors.textDim),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    if (showPrice)
                      Text(
                        money(p.rate),
                        style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: AppColors.accent),
                      ),
                    if (showPrice) const SizedBox(width: 10),
                    if (p.stockOut)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: AppColors.danger,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Text(
                          'OUT OF STOCK',
                          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: Colors.black),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert),
            onSelected: (v) async {
              if (v == 'stock') {
                await catalog.setStockOut(p, !p.stockOut);
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        p.stockOut
                            ? '${p.name} marked OUT OF STOCK - removed from catalog'
                            : '${p.name} is back in the catalog',
                      ),
                    ),
                  );
                }
              } else if (v == 'delete') {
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
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'stock',
                child: Text(p.stockOut ? 'Mark In Stock' : 'Mark Out of Stock'),
              ),
              const PopupMenuItem(
                value: 'delete',
                child: Text('Delete', style: TextStyle(color: AppColors.danger)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
