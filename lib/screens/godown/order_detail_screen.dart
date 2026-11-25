import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app_theme.dart';
import '../../data/local_db.dart';
import '../../models.dart';
import '../../state/orders_provider.dart';
import '../../state/settings_provider.dart';
import '../../widgets/common.dart';

/// Full order view for packing: customer details, and every selected item
/// with its photo, size, variant, rate and quantity.
class OrderDetailScreen extends StatefulWidget {
  final String orderId;
  const OrderDetailScreen({super.key, required this.orderId});

  @override
  State<OrderDetailScreen> createState() => _OrderDetailScreenState();
}

class _OrderDetailScreenState extends State<OrderDetailScreen> {
  List<OrderItem>? _items;

  @override
  void initState() {
    super.initState();
    _loadItems();
  }

  Future<void> _loadItems() async {
    final items = await LocalDb.I.orderItems(widget.orderId);
    if (mounted) setState(() => _items = items);
  }

  /// Watched so the status chip/button rebuild right after Mark as Packed.
  Order? _current() {
    final orders = context.watch<OrdersProvider>().orders;
    for (final o in orders) {
      if (o.id == widget.orderId) return o;
    }
    return null;
  }

  Future<void> _call(String mobile) async {
    try {
      await launchUrl(Uri(scheme: 'tel', path: mobile));
    } catch (_) {}
  }

  Future<void> _markPacked() async {
    await context.read<OrdersProvider>().markPacked(widget.orderId);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Order marked as packed')));
  }

  @override
  Widget build(BuildContext context) {
    final o = _current();
    if (o == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator(color: AppColors.accent)));
    }
    final date = DateFormat('dd MMM yyyy, hh:mm a')
        .format(DateTime.fromMillisecondsSinceEpoch(o.createdAt));

    return Scaffold(
      appBar: AppBar(
        title: Text('Order ${o.id}', style: const TextStyle(fontSize: 19)),
        actions: [StatusChip(packed: o.isPacked), const SizedBox(width: 14)],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _customerCard(o, date),
          const SizedBox(height: 16),
          if (_items == null)
            const Center(child: Padding(padding: EdgeInsets.all(30), child: CircularProgressIndicator(color: AppColors.accent)))
          else if (_items!.isEmpty)
            const EmptyState(icon: Icons.image_outlined, title: 'No items in this order')
          else
            ..._items!.map(_itemCard),
          const SizedBox(height: 16),
          _totalCard(o),
          const SizedBox(height: 18),
          if (!o.isPacked)
            FilledButton.icon(
              onPressed: _markPacked,
              icon: const Icon(Icons.check_circle, size: 28),
              label: const Text('Mark as Packed'),
            )
          else
            Container(
              padding: const EdgeInsets.symmetric(vertical: 18),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppColors.ok, width: 1.4),
              ),
              child: const Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.check_circle, color: AppColors.ok, size: 28),
                  SizedBox(width: 10),
                  Text('Packed', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: AppColors.ok)),
                ],
              ),
            ),
          const SizedBox(height: 30),
        ],
      ),
    );
  }

  Widget _customerCard(Order o, String date) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border, width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(o.customerName,
                    style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w800)),
              ),
              if (o.mobile.isNotEmpty)
                IconButton(
                  tooltip: 'Call ${o.mobile}',
                  icon: const Icon(Icons.call, color: AppColors.accent, size: 28),
                  onPressed: () => _call(o.mobile),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(date, style: const TextStyle(fontSize: 13.5, color: AppColors.textDim)),
          const Divider(height: 22),
          _row(Icons.storefront_outlined, [if (o.shopName.isNotEmpty) o.shopName, if (o.city.isNotEmpty) o.city].join('  •  ')),
          if (o.address.isNotEmpty) ...[
            const SizedBox(height: 10),
            _row(Icons.location_on_outlined, o.address),
          ],
          if (o.mobile.isNotEmpty) ...[
            const SizedBox(height: 10),
            _row(Icons.call_outlined, o.mobile),
          ],
        ],
      ),
    );
  }

  Widget _row(IconData icon, String text) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 20, color: AppColors.textDim),
        const SizedBox(width: 10),
        Expanded(child: Text(text, style: const TextStyle(fontSize: 15.5, height: 1.4))),
      ],
    );
  }

  Widget _itemCard(OrderItem it) {
    final showPrice = context.watch<SettingsProvider>().showPrice;
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border, width: 1.2),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Large photo so packing is easy and clear.
          AspectRatio(
            aspectRatio: 16 / 9,
            child: SyncedImage(photoBase64: it.photoBase64),
          ),
          Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(it.name, maxLines: 2, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                if (it.size.isNotEmpty || it.variant.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    [if (it.size.isNotEmpty) it.size, if (it.variant.isNotEmpty) it.variant].join('  •  '),
                    style: const TextStyle(fontSize: 15, color: AppColors.textDim),
                  ),
                ],
                const SizedBox(height: 10),
                Row(
                  children: [
                    if (showPrice)
                      Text('${money(it.rate)}  x  ${it.qty}',
                          style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: AppColors.accent))
                    else
                      Text('Qty  x  ${it.qty}',
                          style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800)),
                    const Spacer(),
                    if (showPrice)
                      Text(money(it.rate * it.qty),
                          style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800)),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _totalCard(Order o) {
    final showPrice = context.watch<SettingsProvider>().showPrice;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
      decoration: BoxDecoration(
        color: AppColors.surface2,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border, width: 1.2),
      ),
      child: Row(
        children: [
          Text('${o.itemsCount} items', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          const Spacer(),
          if (showPrice)
            Text('Total  ${money(o.total)}',
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: AppColors.accent)),
        ],
      ),
    );
  }
}
