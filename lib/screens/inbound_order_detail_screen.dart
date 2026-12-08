import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_theme.dart';
import '../data/local_db.dart';
import '../data/sync_service.dart';
import '../models.dart';
import '../state/catalog_provider.dart';
import '../state/inbound_provider.dart';
import '../state/orders_provider.dart';
import '../state/settings_provider.dart';
import '../widgets/common.dart';
import 'godown/order_detail_screen.dart' show OrderImageViewer;

/// Full order detail for an INBOUND order (placed by a customer through
/// the catalog web link) - the SAME screen layout as the normal phone
/// order detail (lib/screens/godown/order_detail_screen.dart): customer
/// card, one big natural-ratio photo per product, every variant listed
/// with its own Qty, the full-screen swipeable photo viewer, and
/// Accept / Reject at the bottom. Replaces the old small bottom-sheet
/// summary: the vendor packs from THIS screen exactly like a phone
/// order - variants (A, B, C, D...) and per-variant quantities are
/// clearly readable, no confusion.
class InboundOrderDetailScreen extends StatefulWidget {
  final InboundOrder order;
  const InboundOrderDetailScreen({super.key, required this.order});

  @override
  State<InboundOrderDetailScreen> createState() =>
      _InboundOrderDetailScreenState();
}

class _InboundOrderDetailScreenState extends State<InboundOrderDetailScreen> {
  bool _busy = false;

  /// Resolved product photos (by productId) for this order's line
  /// items: the live catalog photo first, then the Recently Deleted
  /// snapshot, then the product's own base64 - the same resolution
  /// chain the old bottom sheet used.
  final Map<String, _ItemPhoto> _photos = {};

  /// Order items (photos attached) for the shared full-screen viewer.
  List<OrderItem>? _items;

  @override
  void initState() {
    super.initState();
    _resolvePhotos();
  }

  Future<void> _resolvePhotos() async {
    final o = widget.order;
    final catalog = context.read<CatalogProvider>();
    Map<String, Map<String, dynamic>> tombs = {};
    try {
      tombs = await LocalDb.I.productTombstoneSnapshots();
    } catch (_) {}
    for (final it in o.items) {
      if (it.productId.isEmpty || _photos.containsKey(it.productId)) continue;
      final live = catalog.productById(it.productId);
      final snap = tombs[it.productId];
      final path = live?.photoPath ?? (snap?['photo_path'] as String?);
      String? b64;
      if (path == null || path.isEmpty) {
        b64 = live?.photoBase64 ?? (snap?['photo_base64'] as String?);
        if (b64 == null || b64.isEmpty) {
          try {
            b64 = await LocalDb.I.photoBase64For('products', it.productId);
          } catch (_) {}
        }
      }
      _photos[it.productId] = _ItemPhoto(path: path, base64: b64);
    }
    if (!mounted) return;
    setState(() {});
  }

  void _toast(String msg) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _call(String mobile) async {
    try {
      await launchUrl(Uri(scheme: 'tel', path: mobile));
    } catch (_) {}
  }

  Future<void> _accept() async {
    if (_busy) return;
    setState(() => _busy = true);
    final o = widget.order;
    try {
      final localId = await context.read<InboundProvider>().accept(o);
      // The imported order is a normal local order: refresh the Orders
      // tab and let the sync engine push it to every device.
      await context.read<OrdersProvider>().reload();
      SyncService.I.schedule();
      if (!mounted) return;
      Navigator.of(context).pop(true);
      _toast('Imported to Orders as $localId');
    } catch (_) {
      if (!mounted) return;
      setState(() => _busy = false);
      _toast('Imported, but the status update needs internet. It will retry.');
    }
  }

  Future<void> _reject() async {
    if (_busy) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('Reject this order?'),
        content: const Text(
          'The order stays in the list as rejected.\n'
          'It will NOT be imported into your Orders.',
          style: TextStyle(height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx, false),
            child: const Text('No'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.danger,
              foregroundColor: Colors.black,
            ),
            onPressed: () => Navigator.pop(dialogCtx, true),
            child: const Text('Reject'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await context.read<InboundProvider>().reject(widget.order);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (_) {
      if (!mounted) return;
      setState(() => _busy = false);
      _toast('Could not reject. Check your connection and retry.');
    }
  }

  /// Converts the inbound items into [OrderItem]s (photo attached) so
  /// the shared OrderImageViewer can page through them.
  List<OrderItem> _viewerItems(InboundOrder o) {
    return _items ??= [
      for (var i = 0; i < o.items.length; i++)
        OrderItem(
          dbId: i + 1,
          orderId: o.orderNumber,
          productId: o.items[i].productId,
          name: o.items[i].name,
          rate: o.items[i].rate,
          size: o.items[i].size,
          variant: o.items[i].variant,
          qty: o.items[i].qty,
          photoPath: _photos[o.items[i].productId]?.path,
          photoBase64: _photos[o.items[i].productId]?.base64,
        ),
    ];
  }

  String _labelOf(OrderItem it) => it.variant.isNotEmpty ? it.variant : it.size;

  @override
  Widget build(BuildContext context) {
    final o = widget.order;
    final date = DateFormat('dd MMM yyyy, hh:mm a')
        .format(DateTime.fromMillisecondsSinceEpoch(o.createdAt));

    return Scaffold(
      appBar: AppBar(
        title: Text('Order ${o.orderNumber}',
            style: const TextStyle(fontSize: 19)),
        actions: [
          _statusChip(o),
          const SizedBox(width: 10),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _customerCard(o, date),
          const SizedBox(height: 16),
          if (o.items.isEmpty)
            const EmptyState(
                icon: Icons.image_outlined, title: 'No items in this order')
          else
            ..._groupedItemCards(_viewerItems(o)),
          const SizedBox(height: 16),
          _totalCard(o),
          const SizedBox(height: 18),
          if (o.isNew) ...[
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _busy ? null : _reject,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.danger,
                      side: const BorderSide(
                          color: AppColors.danger, width: 1.4),
                      minimumSize: const Size.fromHeight(54),
                    ),
                    child: const Text('Reject'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    onPressed: _busy ? null : _accept,
                    style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(54)),
                    child: _busy
                        ? const SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(
                                color: AppColors.onAccent, strokeWidth: 3),
                          )
                        : const Text('Accept'),
                  ),
                ),
              ],
            ),
          ] else
            _statusBanner(o),
          const SizedBox(height: 30),
        ],
      ),
    );
  }

  Widget _statusChip(InboundOrder o) {
    final rejected = o.status == 'rejected';
    final accepted = o.status == 'accepted';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: rejected
            ? AppColors.danger.withValues(alpha: 0.2)
            : accepted
                ? AppColors.ok
                : AppColors.accent.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(8),
        border: accepted
            ? null
            : Border.all(
                color: rejected ? AppColors.danger : AppColors.accent,
                width: 1),
      ),
      child: Text(
        rejected ? 'REJECTED' : (accepted ? 'ACCEPTED' : 'NEW'),
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w900,
          letterSpacing: 0.5,
          color: rejected
              ? AppColors.danger
              : (accepted ? Colors.black : AppColors.accent),
        ),
      ),
    );
  }

  Widget _statusBanner(InboundOrder o) {
    final accepted = o.status == 'accepted';
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 18),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
            color: accepted ? AppColors.ok : AppColors.danger, width: 1.4),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            accepted ? Icons.check_circle : Icons.cancel_outlined,
            color: accepted ? AppColors.ok : AppColors.danger,
            size: 28,
          ),
          const SizedBox(width: 10),
          Text(
            accepted ? 'Accepted - see it in the Orders tab.' : 'Rejected.',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: accepted ? AppColors.ok : AppColors.danger,
            ),
          ),
        ],
      ),
    );
  }

  Widget _customerCard(InboundOrder o, String date) {
    final shop = o.shopName.isNotEmpty ? o.shopName : o.customerName;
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
                child: Text(shop,
                    style: const TextStyle(
                        fontSize: 21, fontWeight: FontWeight.w800)),
              ),
              if (o.mobile.isNotEmpty)
                IconButton(
                  tooltip: 'Call ${o.mobile}',
                  icon:
                      const Icon(Icons.call, color: AppColors.accent, size: 28),
                  onPressed: () => _call(o.mobile),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(date,
              style:
                  const TextStyle(fontSize: 13.5, color: AppColors.textDim)),
          const Divider(height: 22),
          _row(Icons.storefront_outlined,
              [if (o.shopName.isNotEmpty) o.shopName, if (o.city.isNotEmpty) o.city].join('  •  ')),
          if (o.address.isNotEmpty) ...[
            const SizedBox(height: 10),
            _row(Icons.location_on_outlined, o.address),
          ],
          if (o.mobile.isNotEmpty) ...[
            const SizedBox(height: 10),
            _row(Icons.call_outlined, o.mobile),
          ],
          if (o.note.isNotEmpty) ...[
            const SizedBox(height: 10),
            _row(Icons.sticky_note_2_outlined, o.note),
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
        Expanded(
            child: Text(text,
                style: const TextStyle(fontSize: 15.5, height: 1.4))),
      ],
    );
  }

  /// ONE photo card per PRODUCT (exactly like the normal order detail):
  /// big natural-ratio photo, product name + total Qty, then one row per
  /// ordered variant with its own Qty - A, B, C, D each clearly readable
  /// for packing/verification.
  List<Widget> _groupedItemCards(List<OrderItem> items) {
    final groups = <String, List<OrderItem>>{};
    for (final it in items) {
      groups
          .putIfAbsent(
              it.productId.isEmpty ? 'no-id-${it.name}' : it.productId,
              () => [])
          .add(it);
    }
    return [
      for (var gi = 0; gi < groups.values.length; gi++)
        _itemCard(groups.values.elementAt(gi), gi)
    ];
  }

  Widget _itemCard(List<OrderItem> group, int groupIndex) {
    final showPrice = context.watch<SettingsProvider>().showPrice;
    final first = group.first;
    final totalQty = group.fold<int>(0, (a, i) => a + i.qty);
    final photo = _photos[first.productId];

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
          // ONE photo per product (natural ratio), tap opens the SAME
          // full-screen swipeable viewer a normal order uses.
          NaturalPhoto(
            photoPath: photo?.path,
            photoBase64: photo?.base64,
            onTap: () => _openViewer(first),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 13, 14, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    first.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 19.5, fontWeight: FontWeight.w800),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  'Qty x $totalQty',
                  style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      color: AppColors.accent),
                ),
              ],
            ),
          ),
          // One row per ordered variant: label + qty (and price when
          // Show Price is ON) - the packing line, same row layout as
          // the normal order detail.
          for (final it in group)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 9, 14, 11),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _labelOf(it).isNotEmpty ? _labelOf(it) : 'Item',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 16.5, fontWeight: FontWeight.w800),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    showPrice
                        ? '${money(it.rate)}  x  ${it.qty}'
                        : 'Qty x ${it.qty}',
                    style: TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w700,
                      color: showPrice ? AppColors.accent : AppColors.text,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  void _openViewer(OrderItem it) {
    final items = _viewerItems(widget.order);
    if (items.isEmpty) return;
    var index = 0;
    for (var i = 0; i < items.length; i++) {
      if (items[i].productId == it.productId &&
          items[i].variant == it.variant) {
        index = i;
        break;
      }
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => OrderImageViewer(items: items, initialIndex: index),
      ),
    );
  }

  Widget _totalCard(InboundOrder o) {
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
          Text('${o.itemsCount} items',
              style: const TextStyle(
                  fontSize: 16, fontWeight: FontWeight.w700)),
          const Spacer(),
          if (showPrice)
            Text('Total  ${money(o.total)}',
                style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w900,
                    color: AppColors.accent)),
        ],
      ),
    );
  }
}

/// One resolved product photo for an inbound line item: a private
/// storage file path (preferred) or a base64 transport copy.
class _ItemPhoto {
  final String? path;
  final String? base64;
  const _ItemPhoto({this.path, this.base64});
}
