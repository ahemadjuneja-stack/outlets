import 'package:flutter/material.dart';

import '../../app_theme.dart';
import 'orders_screen.dart';
import '../incoming_orders_screen.dart';

/// The Orders tab - ONE place for all shop work. A segmented control at
/// the top switches between:
///   Orders   - customer orders taken in the catalog (pack pending);
///   Incoming - web orders placed through the shared catalog link
///              (accept imports them into the Orders segment).
/// There is NO separate Incoming tab anymore - the red badge on the
/// Orders tab covers BOTH segments (pending + new incoming counts).
class OrdersTabScreen extends StatefulWidget {
  const OrdersTabScreen({super.key});

  @override
  State<OrdersTabScreen> createState() => _OrdersTabScreenState();
}

class _OrdersTabScreenState extends State<OrdersTabScreen> {
  bool _incoming = false;

  @override
  Widget build(BuildContext context) {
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
                segments: const [
                  ButtonSegment(
                    value: false,
                    icon: Icon(Icons.receipt_long_outlined, size: 19),
                    label: Text('Orders'),
                  ),
                  ButtonSegment(
                    value: true,
                    icon: Icon(Icons.move_to_inbox_outlined, size: 19),
                    label: Text('Incoming'),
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
