import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../app_theme.dart';
import '../../data/local_db.dart';
import '../../data/sync_service.dart';
import '../../models.dart';
import '../../state/orders_provider.dart';
import '../../widgets/common.dart';
import 'order_detail_screen.dart';

/// Customer Orders list for shop staff - SLIM color-coded strips:
/// "CITY - SHOP NAME" on one line (same font, city first), the date +
/// time below in small text, and a compact status chip. Every strip
/// gets its own accent color (cycled) so consecutive orders are easy
/// to tell apart at a glance, and a small strip of the ordered
/// products' photos (snapshotted per line item when the order was
/// placed / imported) so an order can be identified by its products at
/// a glance. The filter defaults to "Pending"; completed orders move
/// to "Done". Tap an order to open the full packing view with product
/// photos (one photo per product, variants listed inside), customer
/// notes and per-item stock tools.
///
/// EMBEDDED: rendered INSIDE the Orders tab (Orders | Incoming segment,
/// see OrdersTabScreen) - no Scaffold/AppBar of its own.
class OrdersScreen extends StatefulWidget {
  const OrdersScreen({super.key});

  @override
  State<OrdersScreen> createState() => _OrdersScreenState();
}

class _OrdersScreenState extends State<OrdersScreen> {
  String _filter = 'new'; // new (Pending) | packed (Done) | cancelled | all

  /// Muted premium palette cycled across the order strips so each
  /// order line has its own color.
  static const List<Color> _stripColors = [
    Color(0xFF7FA6E8), // soft blue
    Color(0xFF6FC7A8), // jade
    Color(0xFFC79BD9), // lavender
    Color(0xFFE8A87F), // warm sand
    Color(0xFF86C3E0), // sky
    Color(0xFFB5C99A), // sage
  ];

  @override
  Widget build(BuildContext context) {
    final orders = context.watch<OrdersProvider>().orders;
    final filtered = switch (_filter) {
      'all' => orders,
      'packed' => orders.where((o) => o.isPacked).toList(),
      'cancelled' => orders.where((o) => o.isCancelled).toList(),
      _ => orders.where((o) => o.isOpen).toList(),
    };

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _chip('Pending', 'new', orders.where((o) => o.isOpen).length),
                const SizedBox(width: 10),
                _chip('Done', 'packed', orders.where((o) => o.isPacked).length),
                const SizedBox(width: 10),
                _chip('Cancelled', 'cancelled',
                    orders.where((o) => o.isCancelled).length),
                const SizedBox(width: 10),
                _chip('All', 'all', orders.length),
              ],
            ),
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
                      itemBuilder: (_, i) => _tile(filtered[i], i),
                    ),
                  ),
        ),
      ],
    );
  }

  Widget _chip(String label, String value, int count) {
    final selected = _filter == value;
    return ChoiceChip(
      label: Text(
        '$label ($count)',
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w800,
          color: selected ? AppColors.onAccent : AppColors.text,
        ),
      ),
      selected: selected,
      onSelected: (_) => setState(() => _filter = value),
      showCheckmark: false,
      selectedColor: AppColors.accent,
      backgroundColor: AppColors.surface,
      side: BorderSide(color: selected ? AppColors.accent : AppColors.border, width: 1.1),
      // Slim filter chips: minimal padding, compact hit area.
      labelPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 0),
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
    );
  }

  /// Slim color-coded strip: "CITY - SHOP NAME" on ONE line in the SAME
  /// font (city first, like "ANJAR - BANSRI NOVELTY"), the date + time
  /// below in small text. No separate yellow city line.
  Widget _tile(Order o, int index) {
    final dt = DateTime.fromMillisecondsSinceEpoch(o.createdAt);
    final when =
        '${DateFormat('dd MMM yyyy').format(dt)}  •  ${DateFormat('hh:mm a').format(dt)}';
    final shop = o.shopName.isNotEmpty ? o.shopName : o.customerName;
    // City first, then the shop - one line, one font.
    final title = o.city.isNotEmpty ? '${o.city} - $shop' : (shop.isNotEmpty ? shop : 'Order');
    final color = _stripColors[index % _stripColors.length];
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border, width: 1.1),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => OrderDetailScreen(orderId: o.id)),
          ),
          child: IntrinsicHeight(
            child: Row(
              children: [
                // Color identity bar for this order line.
                Container(width: 4, decoration: BoxDecoration(color: color, borderRadius: const BorderRadius.only(topLeft: Radius.circular(12), bottomLeft: Radius.circular(12)))),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(10, 9, 12, 9),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: AppColors.text),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          when,
                          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.textDim),
                        ),
                      ],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: _OrderThumbStrip(orderId: o.id),
                ),
                Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: _statusChip(o, color),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Compact PENDING / DONE / CANCELLED chip for the slim strips -
  /// tinted with the order's own color.
  Widget _statusChip(Order o, Color color) {
    final cancelled = o.isCancelled;
    final packed = o.isPacked;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: cancelled
            ? AppColors.danger.withOpacity(0.2)
            : packed
                ? AppColors.ok
                : color.withOpacity(0.18),
        borderRadius: BorderRadius.circular(8),
        border: (packed && !cancelled)
            ? null
            : Border.all(
                color: cancelled ? AppColors.danger : color, width: 1),
      ),
      child: Text(
        cancelled ? 'CANCELLED' : (packed ? 'DONE' : 'PENDING'),
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w900,
          letterSpacing: 0.5,
          color: cancelled
              ? AppColors.danger
              : (packed ? Colors.black : color),
        ),
      ),
    );
  }
}

/// Product-photo strip on an order-list card: up to 3 line-item photo
/// thumbnails from the order's OWN snapshots (one lean indexed query,
/// no base64, never). Orders whose items carry no photos (very old
/// orders) render without a strip - the clean placeholder only appears
/// in the detail view, never as noise in the list.
class _OrderThumbStrip extends StatefulWidget {
  final String orderId;
  const _OrderThumbStrip({required this.orderId});

  @override
  State<_OrderThumbStrip> createState() => _OrderThumbStripState();
}

class _OrderThumbStripState extends State<_OrderThumbStrip> {
  static const double _size = 40.0;
  static const int _maxShown = 3;

  List<String>? _paths;

  @override
  void initState() {
    super.initState();
    _load();
  }
  Future<void> _load() async {
    final paths =
        await LocalDb.I.orderItemPhotoPaths(widget.orderId, limit: _maxShown);
    if (mounted) setState(() => _paths = paths);
  }

  @override
  Widget build(BuildContext context) {
    final paths = _paths;
    if (paths == null) {
      // Reserve the strip's width while the lean query runs so the card
      // does not reflow once the photos arrive.
      return const SizedBox(width: _size, height: _size);
    }
    if (paths.isEmpty) return const SizedBox.shrink();
    return Row(mainAxisSize: MainAxisSize.min, children: [
      for (var i = 0; i < paths.length; i++) ...[
        if (i > 0) const SizedBox(width: 4),
        Container(
          width: _size,
          height: _size,
          decoration: BoxDecoration(
            color: AppColors.photoBg,
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: AppColors.border, width: 1),
          ),
          clipBehavior: Clip.antiAlias,
          child: SyncedImage(
            photoPath: paths[i],
            width: _size,
            height: _size,
            cacheWidth: (_size * 2).round(),
          ),
        ),
      ],
    ]);
  }
}
