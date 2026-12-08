import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../app_theme.dart';
import '../../data/local_db.dart';
import '../../data/sync_service.dart';
import '../../models.dart';
import '../../state/catalog_provider.dart';
import '../../state/inbound_provider.dart';
import '../../state/orders_provider.dart';
import '../../widgets/common.dart';

/// Incoming orders - placed by customers through the SHARE CATALOG
/// LINK (web, no login). Same slim-strip look as Customer Orders:
/// "CITY - SHOP NAME" on one line, date + time below, status chip, and
/// a small strip of the ordered products' photos (resolved from the
/// vendor's own local catalog by productId) so every order can be
/// identified at a glance. Tap for the full order view with per-item
/// photo thumbnails + Accept / Reject:
///   - Accept imports it as a normal order (packable in the Orders
///     segment of the Orders tab, synced to every device - imported
///     exactly once).
///   - Reject keeps it in the list as rejected.
///
/// EMBEDDED: rendered INSIDE the Orders tab (Orders | Incoming segment,
/// see OrdersTabScreen) - no Scaffold/AppBar of its own.
class IncomingOrdersScreen extends StatefulWidget {
  const IncomingOrdersScreen({super.key});

  @override
  State<IncomingOrdersScreen> createState() => _IncomingOrdersScreenState();
}

class _IncomingOrdersScreenState extends State<IncomingOrdersScreen> {
  bool _showNewOnly = true;

  @override
  Widget build(BuildContext context) {
    final inbound = context.watch<InboundProvider>();
    final filtered =
        _showNewOnly ? inbound.orders.where((o) => o.isNew).toList() : inbound.orders;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
          child: Row(
            children: [
              _chip('New', true, inbound.newCount),
              const SizedBox(width: 10),
              _chip('All', false, inbound.orders.length),
              const Spacer(),
              const Text(
                'from your catalog link',
                style: TextStyle(fontSize: 12, color: AppColors.textDim),
              ),
            ],
          ),
        ),
        Expanded(
          child: filtered.isEmpty
              ? const EmptyState(
                  icon: Icons.share_outlined,
                  title: 'No incoming orders yet',
                  subtitle:
                      'Share your catalog link from the Godown tab.\nCustomers order without any login - orders land here.',
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: filtered.length,
                  itemBuilder: (_, i) => _tile(filtered[i]),
                ),
        ),
      ],
    );
  }

  Widget _chip(String label, bool value, int count) {
    final selected = _showNewOnly == value;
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
      onSelected: (_) => setState(() => _showNewOnly = value),
      showCheckmark: false,
      selectedColor: AppColors.accent,
      backgroundColor: AppColors.surface,
      side: BorderSide(
          color: selected ? AppColors.accent : AppColors.border, width: 1.1),
      labelPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 0),
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
    );
  }

  Widget _tile(InboundOrder o) {
    final dt = DateTime.fromMillisecondsSinceEpoch(o.createdAt);
    final when =
        '${DateFormat('dd MMM yyyy').format(dt)}  \u2022  ${DateFormat('hh:mm a').format(dt)}';
    final shop = o.shopName.isNotEmpty ? o.shopName : o.customerName;
    final title = o.city.isNotEmpty ? '${o.city} - $shop' : shop;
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
          onTap: () => _showDetails(o),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 12, 10),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 16.5,
                            fontWeight: FontWeight.w800,
                            color: AppColors.text),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '$when  \u2022  ${o.itemsCount} items  \u2022  ${o.orderNumber}',
                        style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textDim),
                      ),
                    ],
                  ),
                ),
                _InboundThumbStrip(items: o.items),
                const SizedBox(width: 8),
                _statusChip(o),
                const SizedBox(width: 6),
                const Icon(Icons.chevron_right, color: AppColors.textDim),
              ],
            ),
          ),
        ),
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
            ? AppColors.danger.withOpacity(0.2)
            : accepted
                ? AppColors.ok
                : AppColors.accent.withOpacity(0.18),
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

  void _showDetails(InboundOrder o) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (sheetCtx) => _InboundDetailsSheet(order: o),
    );
  }
}

/// Full incoming-order view with Accept / Reject actions.
class _InboundDetailsSheet extends StatefulWidget {
  final InboundOrder order;
  const _InboundDetailsSheet({required this.order});

  @override
  State<_InboundDetailsSheet> createState() => _InboundDetailsSheetState();
}

class _InboundDetailsSheetState extends State<_InboundDetailsSheet> {
  bool _busy = false;

  /// Resolved product photos (by productId) for THIS order's line
  /// items: the live catalog photo first, then the Recently Deleted
  /// snapshot, then the product's own base64. Every line item shows its
  /// product image while packing - with a clean placeholder when the
  /// product truly has no photo.
  final Map<String, _ItemPhoto> _photos = {};

  @override
  void initState() {
    super.initState();
    _resolvePhotos();
  }

  Future<void> _resolvePhotos() async {
    final items = widget.order.items;
    final catalog = context.read<CatalogProvider>();
    Map<String, Map<String, dynamic>> tombs = {};
    try {
      tombs = await LocalDb.I.productTombstoneSnapshots();
    } catch (_) {}
    for (final it in items) {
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
    if (mounted) setState(() {});
  }

  void _toast(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _accept() async {
    if (_busy) return;
    setState(() => _busy = true);
    final o = widget.order;
    try {
      final localId =
          await context.read<InboundProvider>().accept(o);
      // The imported order is a normal local order: refresh the Orders
      // tab and let the sync engine push it to every device.
      await context.read<OrdersProvider>().reload();
      SyncService.I.schedule();
      if (!mounted) return;
      Navigator.of(context).pop();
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
      Navigator.of(context).pop();
    } catch (_) {
      if (!mounted) return;
      setState(() => _busy = false);
      _toast('Could not reject. Check your connection and retry.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final o = widget.order;
    final dt = DateTime.fromMillisecondsSinceEpoch(o.createdAt);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        o.shopName.isNotEmpty ? o.shopName : o.customerName,
                        style: const TextStyle(
                            fontSize: 19, fontWeight: FontWeight.w800),
                      ),
                      if (o.city.isNotEmpty)
                        Text(
                          '${o.city}  \u2022  ${DateFormat('dd MMM, hh:mm a').format(dt)}',
                          style: const TextStyle(
                              fontSize: 13, color: AppColors.textDim),
                        ),
                    ],
                  ),
                ),
                Text(
                  o.orderNumber,
                  style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w800,
                      color: AppColors.accent),
                ),
              ],
            ),
            const Divider(height: 26),
            _kv('Customer', o.customerName),
            if (o.mobile.isNotEmpty) _kv('Mobile', o.mobile),
            if (o.city.isNotEmpty) _kv('City', o.city),
            if (o.address.isNotEmpty) _kv('Address', o.address),
            if (o.note.isNotEmpty) _kv('Note', o.note),
            _kv('Items', '${o.itemsCount}'),
            _kv('Total', money(o.total)),
            const SizedBox(height: 6),
            for (final it in o.items)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  children: [
                    _ItemThumb(photo: _photos[it.productId]),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(it.name,
                              style: const TextStyle(
                                  fontSize: 15.5, fontWeight: FontWeight.w700)),
                          if (it.size.isNotEmpty || it.variant.isNotEmpty)
                            Text(
                              [it.size, it.variant]
                                  .where((s) => s.isNotEmpty)
                                  .join('  \u2022  '),
                              style: const TextStyle(
                                  fontSize: 13, color: AppColors.textDim),
                            ),
                        ],
                      ),
                    ),
                    Text(
                      '${money(it.rate)}  x  ${it.qty}',
                      style: const TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w800,
                          color: AppColors.accent),
                    ),
                  ],
                ),
              ),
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
                      ),
                      child: const Text('Reject'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      onPressed: _busy ? null : _accept,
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
              Center(
                child: Text(
                  o.status == 'accepted'
                      ? 'Accepted - see it in the Orders tab.'
                      : 'Rejected.',
                  style: const TextStyle(
                      fontSize: 14.5, color: AppColors.textDim),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _kv(String k, String v) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 82,
            child: Text(k,
                style: const TextStyle(
                    fontSize: 13.5, color: AppColors.textDim)),
          ),
          Expanded(
            child: Text(v,
                style: const TextStyle(
                    fontSize: 14.5, fontWeight: FontWeight.w700)),
          ),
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

/// A single line-item thumbnail inside the inbound details sheet.
/// Renders the resolved product photo, or the SAME clean placeholder
/// the catalog uses when the product has no photo (deleted, or the
/// vendor never added one) - never a black box.
class _ItemThumb extends StatelessWidget {
  final _ItemPhoto? photo;
  const _ItemThumb({this.photo});

  @override
  Widget build(BuildContext context) {
    final p = photo;
    return Container(
      width: 52,
      height: 52,
      decoration: BoxDecoration(
        color: AppColors.photoBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.border, width: 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: (p != null &&
              ((p.path != null && p.path!.isNotEmpty) ||
                  (p.base64 != null && p.base64!.isNotEmpty)))
          ? SyncedImage(
              photoPath: p.path,
              photoBase64: p.base64,
              width: 52,
              height: 52,
              cacheWidth: 104,
            )
          : const Icon(Icons.image_outlined,
              size: 24, color: AppColors.textDim),
    );
  }
}

/// Compact photo strip on an incoming-order list tile: up to 3 product
/// thumbnails (resolved from the live catalog / Recently Deleted
/// snapshots by productId) + a "+N" count for the rest. Path-only
/// resolution: list tiles never decode or load base64.
class _InboundThumbStrip extends StatefulWidget {
  final List<InboundItem> items;
  const _InboundThumbStrip({required this.items});

  @override
  State<_InboundThumbStrip> createState() => _InboundThumbStripState();
}

class _InboundThumbStripState extends State<_InboundThumbStrip> {
  final Map<String, String?> _paths = {};
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void didUpdateWidget(_InboundThumbStrip old) {
    super.didUpdateWidget(old);
    if (old.items != widget.items) _resolve();
  }

  Future<void> _resolve() async {
    final catalog = context.read<CatalogProvider>();
    final ids = <String>{};
    for (final it in widget.items) {
      if (it.productId.isNotEmpty) ids.add(it.productId);
    }
    Map<String, Map<String, dynamic>> tombs = {};
    try {
      tombs = await LocalDb.I.productTombstoneSnapshots();
    } catch (_) {}
    for (final id in ids) {
      final live = catalog.productById(id);
      final path = live?.photoPath ?? (tombs[id]?['photo_path'] as String?);
      _paths[id] = (path != null && path.isNotEmpty) ? path : null;
    }
    if (mounted) setState(() => _loaded = true);
  }

  @override
  Widget build(BuildContext context) {
    const size = 40.0;
    const maxShown = 3;
    if (!_loaded && widget.items.isNotEmpty) {
      // Placeholder boxes while the (fast, local) lookup runs, so the
      // tile height does not jump.
      return Row(mainAxisSize: MainAxisSize.min, children: [
        for (var i = 0; i < widget.items.length.clamp(1, maxShown); i++) ...[
          if (i > 0) const SizedBox(width: 4),
          _stripThumb(null, size),
        ],
      ]);
    }
    final shown = <Widget>[
      for (final it in widget.items.take(maxShown))
        _stripThumb(_paths[it.productId], size),
    ];
    var extra = 0;
    if (widget.items.length > maxShown) {
      extra = widget.items.length - maxShown;
    }
    if (shown.isEmpty) return const SizedBox.shrink();
    return Row(mainAxisSize: MainAxisSize.min, children: [
      for (var i = 0; i < shown.length; i++) ...[
        if (i > 0) const SizedBox(width: 4),
        shown[i],
      ],
      if (extra > 0) ...[
        const SizedBox(width: 4),
        Container(
          width: 26,
          height: size,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: AppColors.surface2,
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: AppColors.border, width: 1),
          ),
          child: Text(
            '+$extra',
            style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w800,
                color: AppColors.textDim),
          ),
        ),
      ],
    ]);
  }

  Widget _stripThumb(String? path, double size) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: AppColors.photoBg,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: AppColors.border, width: 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: (path != null && path.isNotEmpty)
          ? SyncedImage(
              photoPath: path,
              width: size,
              height: size,
              cacheWidth: (size * 2).round(),
            )
          : const Icon(Icons.image_outlined,
              size: 18, color: AppColors.textDim),
    );
  }
}
