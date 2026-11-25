import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app_theme.dart';
import '../../data/update_service.dart';
import '../../state/auth_provider.dart';
import '../../state/catalog_provider.dart';
import '../../state/orders_provider.dart';
import '../../widgets/common.dart';
import 'edit_names_thumbs_screen.dart';
import 'inventory_screen.dart';
import 'manage_categories_screen.dart';
import 'orders_screen.dart';
import 'recently_deleted_screen.dart';
import '../settings_screen.dart';

/// Godown tab - clean minimal home for shop staff:
///   1. Orders strip FIRST, with a red badge count of pending orders.
///   2. 1:1 square icons with short labels: Orders, Inventory,
///      Edit Name & Photo, Categories.
///   3. Recently Deleted at the bottom.
class GodownScreen extends StatelessWidget {
  const GodownScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final catalog = context.watch<CatalogProvider>();
    final orders = context.watch<OrdersProvider>();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Godown'),
        actions: [
          const SyncPill(),
          // Small Settings button on the Godown screen too.
          IconButton(
            tooltip: 'Settings',
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const SettingsScreen()),
            ),
          ),
          PopupMenuButton<String>(
            onSelected: (v) async {
              if (v == 'update') {
                await checkForUpdateAndPrompt(context);
              } else if (v == 'deleted') {
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const RecentlyDeletedScreen()),
                );
              } else if (v == 'logout') {
                await context.read<AuthProvider>().signOut();
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'update', child: Text('Check for Update')),
              PopupMenuItem(value: 'deleted', child: Text('Recently Deleted')),
              PopupMenuItem(value: 'logout', child: Text('Sign Out')),
            ],
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // ---------------- Orders strip (first) ----------------
          _ordersStrip(context, orders.pendingCount),
          const SizedBox(height: 16),
          // ---------------- 1:1 square icons ----------------
          LayoutBuilder(
            builder: (context, cons) {
              final count = cons.maxWidth > 640 ? 4 : 2;
              final tiles = [
                _SquareTile(
                  icon: Icons.receipt_long_outlined,
                  label: 'Orders',
                  sublabel: orders.pendingCount > 0 ? '${orders.pendingCount} pending' : null,
                  sublabelRed: true,
                  onTap: () => _go(context, const OrdersScreen()),
                ),
                _SquareTile(
                  icon: Icons.inventory_2_outlined,
                  label: 'Inventory',
                  sublabel: '${catalog.inventoryProducts.length} items',
                  onTap: () => _go(context, const InventoryScreen()),
                ),
                _SquareTile(
                  icon: Icons.edit_outlined,
                  label: 'Edit Name & Photo',
                  onTap: () => _go(context, const EditNamesThumbsScreen()),
                ),
                _SquareTile(
                  icon: Icons.category_outlined,
                  label: 'Categories',
                  sublabel: '${catalog.categories.length} categories',
                  onTap: () => _go(context, const ManageCategoriesScreen()),
                ),
              ];
              return GridView.count(
                crossAxisCount: count,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 14,
                crossAxisSpacing: 14,
                childAspectRatio: 1, // 1:1 square icons
                children: tiles,
              );
            },
          ),
          const SizedBox(height: 16),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.text,
              side: const BorderSide(color: AppColors.border, width: 1.4),
              minimumSize: const Size.fromHeight(56),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            ),
            onPressed: () => _go(context, const RecentlyDeletedScreen()),
            icon: const Icon(Icons.restore, size: 26),
            label: const Text('Recently Deleted', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  void _go(BuildContext context, Widget screen) {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));
  }

  /// Orders section shown first on the Godown main screen, with a red
  /// badge/popup count of pending orders.
  Widget _ordersStrip(BuildContext context, int pending) {
    return Material(
      color: AppColors.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: AppColors.border, width: 1.2),
      ),
      child: InkWell(
        onTap: () => _go(context, const OrdersScreen()),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
          child: Row(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: const BoxDecoration(
                  color: AppColors.surface2,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: const Icon(Icons.receipt_long, size: 30, color: AppColors.accent),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Orders', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 3),
                    Text(
                      pending > 0 ? '$pending pending - tap to pack' : 'All packed',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: pending > 0 ? AppColors.danger : AppColors.textDim,
                      ),
                    ),
                  ],
                ),
              ),
              if (pending > 0)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                  decoration: BoxDecoration(
                    color: AppColors.danger,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    '$pending',
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w900,
                      color: Colors.black,
                    ),
                  ),
                )
              else
                const Icon(Icons.chevron_right, size: 30, color: AppColors.textDim),
            ],
          ),
        ),
      ),
    );
  }
}

/// One 1:1 square icon tile with a short label and minimal extra text.
class _SquareTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final String? sublabel;
  final bool sublabelRed;
  final VoidCallback onTap;

  const _SquareTile({
    required this.icon,
    required this.label,
    required this.onTap,
    this.sublabel,
    this.sublabelRed = false,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: AppColors.border, width: 1.2),
      ),
      child: InkWell(
        onTap: onTap,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 44, color: AppColors.accent),
              const SizedBox(height: 12),
              Text(
                label,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, height: 1.2),
              ),
              if (sublabel != null) ...[
                const SizedBox(height: 4),
                Text(
                  sublabel!,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: sublabelRed ? AppColors.danger : AppColors.textDim,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
