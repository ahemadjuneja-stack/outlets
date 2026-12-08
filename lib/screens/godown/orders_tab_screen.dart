import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app_theme.dart';
import '../../state/inbound_provider.dart';
import '../../state/orders_provider.dart';
import 'orders_screen.dart';
import '../incoming_orders_screen.dart';

/// The Orders tab - ONE place for all shop work. A segmented control at
/// the top switches between:
///   Orders   - customer orders taken in the catalog (pack pending);
///   Incoming - web orders placed through the shared catalog link
///              (accept imports them into the Orders segment).
/// There is NO separate Incoming tab anymore - the red badge on the
/// Orders tab covers BOTH segments (pending + new incoming counts).
///
/// Each SEGMENT carries its own live pending badge too: the Incoming
/// segment shows the number of NEW (`new` / pending) inbound orders and
/// the Orders segment the number of pending orders. Both read the SAME
/// providers as the bottom-bar badge, so every count stays in sync.
class OrdersTabScreen extends StatefulWidget {
  const OrdersTabScreen({super.key});

  @override
  State<OrdersTabScreen> createState() => _OrdersTabScreenState();
}

class _OrdersTabScreenState extends State<OrdersTabScreen> {
  bool _incoming = false;

  @override
  Widget build(BuildContext context) {
    // Watched so a new inbound order (or a status flip) instantly
    // updates the segment badges while this tab is open.
    final incomingNew = context.watch<InboundProvider>().newCount;
    final pendingOrders = context.watch<OrdersProvider>().pendingCount;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Orders'),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(58),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
            child: SizedBox(
              width: double.infinity,
              child: SegmentedButton<bool>(
                segments: [
                  ButtonSegment(
                    value: false,
                    icon: const Icon(Icons.receipt_long_outlined, size: 19),
                    label: _SegmentLabel(
                      text: 'Orders',
                      count: pendingOrders,
                      color: AppColors.danger,
                    ),
                  ),
                  ButtonSegment(
                    value: true,
                    icon: const Icon(Icons.move_to_inbox_outlined, size: 19),
                    label: _SegmentLabel(
                      text: 'Incoming',
                      count: incomingNew,
                      color: AppColors.danger,
                    ),
                  ),
                ],
                selected: {_incoming},
                onSelectionChanged: (sel) =>
                    setState(() => _incoming = sel.first),
                style: SegmentedButton.styleFrom(
                  backgroundColor: AppColors.surface,
                  selectedForegroundColor: AppColors.onAccent,
                  side: BorderSide(
                    color: _incoming
                        ? AppColors.accent
                        : AppColors.border,
                    width: 1.2,
                  ),
                ),
                showSelectedIcon: false,
              ),
            ),
          ),
        ),
      ),
      // IndexedStack keeps both segments alive: scroll positions and the
      // open filter survive switching back and forth. (PIN protection is
      // applied once at TAB level in home_shell.dart - the segment does
      // not re-ask inside the tab.)
      body: IndexedStack(
        index: _incoming ? 1 : 0,
        children: const [
          OrdersScreen(),
          IncomingOrdersScreen(),
        ],
      ),
    );
  }
}

/// Segment label with a small pending-count pill. The pill appears ONLY
/// when the count is above zero (a zero badge is noise, and it would
/// also break the "Pending (0)" / "New (0)" empty-state expectations of
/// the tab tests).
class _SegmentLabel extends StatelessWidget {
  final String text;
  final int count;
  final Color color;

  const _SegmentLabel({
    required this.text,
    required this.count,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final label = Text(text);
    if (count <= 0) return label;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(child: label),
        const SizedBox(width: 6),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(9),
          ),
          constraints: const BoxConstraints(minWidth: 17),
          child: Text(
            '$count',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w900,
              color: Colors.black,
              height: 1.15,
            ),
          ),
        ),
      ],
    );
  }
}
