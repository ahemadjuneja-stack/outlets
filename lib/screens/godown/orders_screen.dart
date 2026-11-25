import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../app_theme.dart';
import '../../data/sync_service.dart';
import '../../models.dart';
import '../../state/orders_provider.dart';
import '../../state/settings_provider.dart';
import '../../widgets/common.dart';
import 'order_detail_screen.dart';

/// Customer Orders list for shop staff: Date, Customer Name, Shop Name and
/// City. The filter defaults to "Pending"; completed orders move to
/// "Done". Tap an order to open the full packing view with product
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

  Widget _tile(Order o) {
    final showPrice = context.watch<SettingsProvider>().showPrice;
    final date = DateFormat('dd MMM yyyy').format(DateTime.fromMillisecondsSinceEpoch(o.createdAt));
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
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => OrderDetailScreen(orderId: o.id)),
          ),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(date, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: AppColors.textDim)),
                    const Spacer(),
                    StatusChip(packed: o.isPacked),
                  ],
                ),
                const SizedBox(height: 10),
                Text(o.customerName, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
                const SizedBox(height: 4),
                Text(
                  [
                    if (o.shopName.isNotEmpty) o.shopName,
                    if (o.city.isNotEmpty) o.city,
                  ].join('  •  '),
                  style: const TextStyle(fontSize: 15, color: AppColors.textDim),
                ),
                if (o.note.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(Icons.sticky_note_2_outlined, size: 17, color: AppColors.accent),
                      const SizedBox(width: 7),
                      Expanded(
                        child: Text(
                          o.note,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13.5, color: AppColors.textDim, height: 1.35),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 8),
                Text(
                  showPrice ? '${o.itemsCount} items  •  ${money(o.total)}' : '${o.itemsCount} items',
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.accent),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
