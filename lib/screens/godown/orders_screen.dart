import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../app_theme.dart';
import '../../data/sync_service.dart';
import '../../models.dart';
import '../../state/orders_provider.dart';
import '../../widgets/common.dart';
import 'order_detail_screen.dart';

/// Customer Orders list for shop staff - SLIM strips: the customer name
/// big and bold, the date + time below in small text, and a compact
/// status chip. The filter defaults to "Pending"; completed orders move
/// to "Done". Tap an order to open the full packing view with product
/// photos (swipeable), customer notes and per-item stock tools.
class OrdersScreen extends StatefulWidget {
  const OrdersScreen({super.key});

  @override
  State<OrdersScreen> createState() => _OrdersScreenState();
}

class _OrdersScreenState extends State<OrdersScreen> {
  String _filter = 'new'; // new (Pending) | packed (Done) | all

  @override
  Widget build(BuildContext context) {
    final orders = context.watch<OrdersProvider>().orders;
    final filtered = _filter == 'all'
        ? orders
        : orders.where((o) => _filter == 'new' ? !o.isPacked : o.isPacked).toList();

    return Scaffold(
      appBar: AppBar(title: const Text('Customer Orders')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
            child: Row(
              children: [
                _chip('Pending', 'new', orders.where((o) => !o.isPacked).length),
                const SizedBox(width: 10),
                _chip('Done', 'packed', orders.where((o) => o.isPacked).length),
                const SizedBox(width: 10),
                _chip('All', 'all', orders.length),
              ],
            ),
          ),
          Expanded(
            child: filtered.isEmpty
                ? const EmptyState(
                    icon: Icons.receipt_long_outlined,
                    title: 'No orders yet',
                    subtitle: 'Orders taken in the Catalog tab appear here\nfor packing - even offline.',
                  )
                : RefreshIndicator(
                    color: AppColors.accent,
                    backgroundColor: AppColors.surface,
                    onRefresh: () async {
                      // Pull to refresh: force a cloud sync; providers
                      // reload automatically when the sync finishes.
                      await SyncService.I.run();
                    },
                    child: ListView.builder(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.all(16),
                      itemCount: filtered.length,
                      itemBuilder: (_, i) => _tile(filtered[i]),
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _chip(String label, String value, int count) {
    final selected = _filter == value;
    return ChoiceChip(
      label: Text(
        '$label ($count)',
        style: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w800,
          color: selected ? AppColors.onAccent : AppColors.text,
        ),
      ),
      selected: selected,
      onSelected: (_) => setState(() => _filter = value),
      showCheckmark: false,
      selectedColor: AppColors.accent,
      backgroundColor: AppColors.surface,
      side: BorderSide(color: selected ? AppColors.accent : AppColors.border, width: 1.2),
      labelPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    );
  }

  /// Slim strip: the customer name big and bold, the SHOP NAME and CITY
  /// clearly together on the second line (with icons), the date + time
  /// below in small text, and a compact status chip.
  Widget _tile(Order o) {
    final dt = DateTime.fromMillisecondsSinceEpoch(o.createdAt);
    final when =
        '${DateFormat('dd MMM yyyy').format(dt)}  •  ${DateFormat('hh:mm a').format(dt)}';
    final name = o.customerName.isNotEmpty
        ? o.customerName
        : (o.shopName.isNotEmpty ? o.shopName : 'Order');
    final shopCity = [
      if (o.shopName.isNotEmpty) o.shopName,
      if (o.city.isNotEmpty) o.city,
    ].where((e) => e.isNotEmpty).join('  •  ');
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border, width: 1.2),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => OrderDetailScreen(orderId: o.id)),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w800),
                      ),
                      if (shopCity.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            const Icon(Icons.storefront_outlined,
                                size: 15, color: AppColors.accent),
                            const SizedBox(width: 5),
                            Expanded(
                              child: Text(
                                shopCity,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.accent,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                      const SizedBox(height: 3),
                      Text(
                        when,
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textDim),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                _statusChip(o.isPacked),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Compact PENDING / DONE chip for the slim strips.
  Widget _statusChip(bool packed) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: packed ? AppColors.ok : AppColors.accent,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        packed ? 'DONE' : 'PENDING',
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w900,
          letterSpacing: 0.5,
          color: packed ? Colors.black : AppColors.onAccent,
        ),
      ),
    );
  }
}
