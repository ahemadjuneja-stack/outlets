import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../app_theme.dart';
import '../../data/sync_service.dart';
import '../../models.dart';
import '../../state/inbound_provider.dart';
import '../../state/orders_provider.dart';
import '../../widgets/common.dart';

/// Incoming orders - placed by customers through the SHARE CATALOG
/// LINK (web, no login). Same slim-strip look as Customer Orders:
/// "CITY - SHOP NAME" on one line, date + time below, status chip.
/// Tap for the full order view with Accept / Reject:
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
            if (o.note.isNotEmpty) _kv('Note', o.note),
            _kv('Items', '${o.itemsCount}'),
            _kv('Total', money(o.total)),
            const SizedBox(height: 6),
            for (final it in o.items)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  children: [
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
