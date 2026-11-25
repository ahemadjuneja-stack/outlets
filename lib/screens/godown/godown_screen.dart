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

/// Godown tab - large, clear entry points for shop staff.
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
          PopupMenuButton<String>(
            onSelected: (v) async {
              if (v == 'settings') {
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const SettingsScreen()),
                );
              } else if (v == 'update') {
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
              PopupMenuItem(value: 'settings', child: Text('Settings')),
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
          LayoutBuilder(
            builder: (context, cons) {
              final wide = cons.maxWidth > 640;
              final children = [
                _BigCard(
                  icon: Icons.inventory_2_outlined,
                  title: 'Inventory',
                  subtitle: 'Add products with photos & flexible variants',
                  badge: '+',
                  countLabel: '${catalog.inventoryProducts.length} items',
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const InventoryScreen()),
                  ),
                ),
                _BigCard(
                  icon: Icons.category_outlined,
                  title: 'Categories',
                  subtitle: 'Add & delete categories and subcategories',
                  countLabel: '${catalog.categories.length} categories',
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const ManageCategoriesScreen()),
                  ),
                ),
                _BigCard(
                  icon: Icons.edit_outlined,
                  title: 'Edit Names & Photos',
                  subtitle: 'Rename and replace thumbnails',
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const EditNamesThumbsScreen()),
                  ),
                ),
                _BigCard(
                  icon: Icons.receipt_long_outlined,
                  title: 'Customer Orders',
                  subtitle: 'View orders and pack with photos',
                  countLabel: '${orders.newCount} new',
                  showNewBadge: orders.newCount > 0,
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const OrdersScreen()),
                  ),
                ),
              ];
              if (wide) {
                return Column(
                  children: [
                    Row(children: [Expanded(child: children[0]), const SizedBox(width: 16), Expanded(child: children[1])]),
                    const SizedBox(height: 16),
                    Row(children: [Expanded(child: children[2]), const SizedBox(width: 16), Expanded(child: children[3])]),
                  ],
                );
              }
              return Column(
                children: [
                  children[0],
                  const SizedBox(height: 16),
                  children[1],
                  const SizedBox(height: 16),
                  children[2],
                  const SizedBox(height: 16),
                  children[3],
                ],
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
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const RecentlyDeletedScreen()),
            ),
            icon: const Icon(Icons.restore, size: 26),
            label: const Text('Recently Deleted', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}

class _BigCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final String? badge;
  final String? countLabel;
  final bool showNewBadge;
  final VoidCallback onTap;

  const _BigCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.badge,
    this.countLabel,
    this.showNewBadge = false,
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
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(icon, size: 46, color: AppColors.accent),
                  const Spacer(),
                  if (badge != null)
                    Container(
                      width: 34,
                      height: 34,
                      alignment: Alignment.center,
                      decoration: const BoxDecoration(color: AppColors.accent, shape: BoxShape.circle),
                      child: Text(
                        badge!,
                        style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: AppColors.onAccent),
                      ),
                    ),
                  if (showNewBadge)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: AppColors.danger,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Text(
                        'NEW',
                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w900, color: Colors.black),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              Text(title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
              const SizedBox(height: 6),
              Text(
                subtitle,
                style: const TextStyle(fontSize: 14.5, color: AppColors.textDim, height: 1.35),
              ),
              if (countLabel != null) ...[
                const SizedBox(height: 10),
                Text(
                  countLabel!,
                  style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: AppColors.accent),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
