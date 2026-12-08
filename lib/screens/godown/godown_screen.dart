import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app_theme.dart';
import '../../config/build_config.dart';
import '../../data/update_service.dart';
import '../../data/share_catalog.dart';
import '../../state/auth_provider.dart';
import '../../state/catalog_provider.dart';
import '../../state/orders_provider.dart';
import '../../utils/app_share.dart';
import '../../widgets/common.dart';
import 'inventory_screen.dart';
import 'manage_categories_screen.dart';
import 'orders_tab_screen.dart';
import 'recently_deleted_screen.dart';
import 'share_catalog_screen.dart';
import '../settings_screen.dart';

/// Godown tab - clean minimal home for shop staff:
///   1. Orders strip FIRST (the ONLY Orders entry), with a red badge
///      count of pending orders - no second Orders icon below it.
///   2. 1:1 square icons with short labels: Inventory, Categories
///      (adding, renaming and thumbnails all happen there).
///   3. Recently Deleted at the bottom.
class GodownScreen extends StatelessWidget {
  const GodownScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final catalog = context.watch<CatalogProvider>();
    final orders = context.watch<OrdersProvider>();

    return Scaffold(
      appBar: AppBar(
        // Brand logo header, matching the catalog screen.
        title: const BrandMark(height: 30),
        actions: [
          const SyncPill(),
          // WhatsApp share of the catalog link (v2: one of the TWO share
          // buttons in the whole app - this one and the order detail).
          IconButton(
            tooltip: 'Share catalog on WhatsApp',
            icon: const Icon(Icons.share_outlined),
            onPressed: () => _quickShareCatalog(context),
          ),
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
            itemBuilder: (_) => [
              // The Play Store build is updated by the store, so it must
              // not offer a GitHub APK self-update at all.
              if (BuildConfig.otaEnabled)
                const PopupMenuItem(
                    value: 'update', child: Text('Check for Update')),
              const PopupMenuItem(value: 'deleted', child: Text('Recently Deleted')),
              const PopupMenuItem(value: 'logout', child: Text('Sign Out')),
            ],
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // ---------------- Orders strip (first) ----------------
          _ordersStrip(context, orders.pendingCount),
          const SizedBox(height: 12),
          // ---------------- Share catalog link strip ----------------
          _shareStrip(context),
          const SizedBox(height: 16),
          // ---------------- 1:1 square icons ----------------
          // (No Orders tile here - the Orders strip on top already
          // covers it; showing it twice is confusing.)
          LayoutBuilder(
            builder: (context, cons) {
              final count = cons.maxWidth > 640 ? 3 : 2;
              final tiles = [
                _SquareTile(
                  icon: Icons.inventory_2_outlined,
                  label: 'Inventory',
                  sublabel: '${catalog.inventoryProducts.length} items',
                  onTap: () => _go(context, const InventoryScreen()),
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
              minimumSize: const Size.fromHeight(50),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            ),
            onPressed: () => _go(context, const RecentlyDeletedScreen()),
            icon: const Icon(Icons.restore, size: 21),
            label: const Text('Recently Deleted', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  void _go(BuildContext context, Widget screen) {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));
  }

  /// Quick share: reuses the vendor's single link (or creates it first)
  /// and opens WhatsApp with the STRICTLY OUTLET-branded catalog
  /// message. NO clipboard - the text arrives inside WhatsApp / the
  /// share sheet. No business-name lookup: the OUTLET text needs no
  /// Firestore round trip, so WhatsApp opens immediately.
  Future<void> _quickShareCatalog(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final service = ShareCatalogService();
      final link = await service.createOrGet();
      await shareViaWhatsApp(buildCatalogShareText(link.url));
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text(ShareCatalogService.describeError(e))),
      );
    }
  }

  /// "Share Catalog Link" strip: opens the single-link management
  /// screen (link URL, WhatsApp share, Revoke, Create New Link).
  Widget _shareStrip(BuildContext context) {
    return Material(
      color: AppColors.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: AppColors.accent, width: 1.2),
      ),
      child: InkWell(
        onTap: () => _go(context, const ShareCatalogScreen()),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: const BoxDecoration(
                  color: AppColors.surface2,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: const Icon(Icons.share_outlined, size: 22, color: AppColors.accent),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Share Catalog Link',
                        style: TextStyle(fontSize: 17.5, fontWeight: FontWeight.w800)),
                    SizedBox(height: 2),
                    Text(
                      'One permanent link - share on WhatsApp',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textDim,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, size: 24, color: AppColors.textDim),
            ],
          ),
        ),
      ),
    );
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
        onTap: () => _go(context, const OrdersTabScreen()),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: const BoxDecoration(
                  color: AppColors.surface2,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: const Icon(Icons.receipt_long, size: 24, color: AppColors.accent),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Orders', style: TextStyle(fontSize: 17.5, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 2),
                    Text(
                      pending > 0 ? '$pending pending - tap to pack' : 'All packed',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: pending > 0 ? AppColors.danger : AppColors.textDim,
                      ),
                    ),
                  ],
                ),
              ),
              if (pending > 0)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: AppColors.danger,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    '$pending',
                    style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w900,
                      color: Colors.black,
                    ),
                  ),
                )
              else
                const Icon(Icons.chevron_right, size: 24, color: AppColors.textDim),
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
  final VoidCallback onTap;

  const _SquareTile({
    required this.icon,
    required this.label,
    required this.onTap,
    this.sublabel,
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
              Icon(icon, size: 34, color: AppColors.accent),
              const SizedBox(height: 9),
              Text(
                label,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, height: 1.2),
              ),
              if (sublabel != null) ...[
                const SizedBox(height: 3),
                Text(
                  sublabel!,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textDim,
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
