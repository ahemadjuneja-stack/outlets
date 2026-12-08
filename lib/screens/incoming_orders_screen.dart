import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../app_theme.dart';
import '../../data/local_db.dart';
import '../../models.dart';
import '../../state/catalog_provider.dart';
import '../../state/inbound_provider.dart';
import '../../widgets/common.dart';
import 'inbound_order_detail_screen.dart';

/// Incoming orders - placed by customers through the SHARE CATALOG
/// LINK (web, no login). Same slim-strip look as Customer Orders:
/// "CITY - SHOP NAME" on one line, date + time below, status chip, and
/// a small strip of the ordered products' photos (resolved from the
/// vendor's own local catalog by productId) so every order can be
/// identified at a glance. Tap opens the SAME full order detail screen
/// a normal phone order uses (big photos, every variant with its Qty,
/// swipeable photo viewer) with Accept / Reject:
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
              const SizedBox(width: 10),
              // Flexible: with a large accessibility text scale this
              // label must ellipsis instead of pushing the chips out
              // of the screen (a horizontal overflow).
              const Expanded(
                child: Text(
                  'from your catalog link',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.right,
                  style: TextStyle(fontSize: 12, color: AppColors.textDim),
                ),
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
    // Full order detail screen (like a normal phone order) - NOT the old
    // small bottom sheet: the vendor packs from the same comfortable
    // layout, with big photos, per-variant rows and the photo viewer.
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => InboundOrderDetailScreen(order: o),
      ),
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
