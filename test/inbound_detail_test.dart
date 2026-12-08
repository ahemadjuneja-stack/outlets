import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:outlet/models.dart';
import 'package:outlet/screens/godown/order_detail_screen.dart'
    show OrderImageViewer;
import 'package:outlet/screens/inbound_order_detail_screen.dart';
import 'package:outlet/screens/incoming_orders_screen.dart';
import 'package:outlet/state/catalog_provider.dart';
import 'package:outlet/state/inbound_provider.dart';
import 'package:outlet/state/orders_provider.dart';
import 'package:outlet/state/settings_provider.dart';
import 'package:outlet/widgets/common.dart';

/// The inbound (catalog-link) order detail must be the SAME full screen
/// as a normal phone order: big photo per product, one row per variant
/// with its own Qty, the swipeable photo viewer, and Accept / Reject -
/// not the old small bottom-sheet summary.
InboundOrder _order() => InboundOrder(
      id: 'inb1',
      orderNumber: 'INB26120806181',
      customerName: 'Juneja',
      shopName: 'Gurunanan Store',
      city: 'Dhoraji',
      mobile: '9876543210',
      note: 'Handle carefully',
      status: 'new',
      total: 0,
      createdAt: DateTime(2026, 12, 8, 11, 48).millisecondsSinceEpoch,
      items: const [
        InboundItem(
            productId: 'p1', name: 'Compact', rate: 0, variant: 'A', qty: 2),
        InboundItem(
            productId: 'p1', name: 'Compact', rate: 0, variant: 'B', qty: 1),
        InboundItem(
            productId: 'p2', name: 'Lipstick', rate: 0, variant: 'C', qty: 4),
      ],
    );

Widget _host(Widget child) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider(create: (_) => CatalogProvider()),
      ChangeNotifierProvider(create: (_) => InboundProvider()),
      ChangeNotifierProvider(create: (_) => OrdersProvider()),
      ChangeNotifierProvider.value(value: SettingsProvider.I),
    ],
    child: MaterialApp(home: Scaffold(body: child)),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // A tall PHONE-shaped surface (430 logical px wide, pixelRatio 1)
  // so the whole scrollable detail (customer card + every product
  // card) is built in one frame - ListView children are lazy.
  void tallSurface(WidgetTester tester) {
    tester.view.physicalSize = const Size(430, 3400);
    tester.view.devicePixelRatio = 1.0;
  }

  testWidgets(
      'the inbound detail shows EVERY variant with its own Qty '
      '(packing/verification view)', (tester) async {
    tallSurface(tester);
    await tester.pumpWidget(_host(InboundOrderDetailScreen(order: _order())));
    await tester.pumpAndSettle();

    // Product headers with the product's TOTAL qty...
    expect(find.text('Compact'), findsOneWidget);
    expect(find.text('Lipstick'), findsOneWidget);
    expect(find.text('Qty x 3'), findsOneWidget); // A(2) + B(1)
    // ...and one packing row per variant, each with its own Qty.
    expect(find.text('A'), findsOneWidget);
    expect(find.text('Qty x 2'), findsOneWidget);
    expect(find.text('B'), findsOneWidget);
    expect(find.text('Qty x 1'), findsOneWidget);
    expect(find.text('C'), findsOneWidget);
    // C's row AND Lipstick's total header both say Qty x 4 (4 = 4).
    expect(find.text('Qty x 4'), findsNWidgets(2));
    // Customer details from the web checkout.
    expect(find.text('Gurunanan Store'), findsOneWidget);
    expect(find.textContaining('Dhoraji'), findsWidgets);
    // The Accept / Reject actions live on the full screen now.
    expect(find.text('Accept'), findsOneWidget);
    expect(find.text('Reject'), findsOneWidget);
  });

  testWidgets('tapping a product photo opens the swipeable photo viewer '
      'with the variant + qty caption', (tester) async {
    tallSurface(tester);
    await tester.pumpWidget(_host(InboundOrderDetailScreen(order: _order())));
    await tester.pumpAndSettle();

    // Tap the first product's photo card (placeholder photo, same area).
    await tester.tap(find.byType(NaturalPhoto).first);
    await tester.pumpAndSettle();

    // The SAME full-screen viewer a normal order uses is on the stack.
    expect(find.byType(OrderImageViewer), findsOneWidget);
    expect(find.text('1 / 3'), findsOneWidget);
    // Caption bar: which item + variant + qty you are looking at.
    expect(find.textContaining('Qty 2'), findsOneWidget);
    expect(find.textContaining('A'), findsWidgets);
  });

  testWidgets(
      'the Incoming list tile opens the FULL detail screen, '
      'not a bottom sheet', (tester) async {
    tallSurface(tester);
    final inbound = InboundProvider();
    inbound.orders = [_order()];
    await tester.pumpWidget(_host(ChangeNotifierProvider.value(
      value: inbound,
      child: const IncomingOrdersScreen(),
    )));
    await tester.pumpAndSettle();

    expect(find.textContaining('Dhoraji'), findsOneWidget); // list tile
    await tester.tap(find.textContaining('INB26120806181'));
    await tester.pumpAndSettle();

    // Full-screen order detail (its own AppBar + Accept), NOT a modal
    // bottom sheet.
    expect(find.byType(InboundOrderDetailScreen), findsOneWidget);
    expect(find.text('Order INB26120806181'), findsOneWidget);
    expect(find.text('Qty x 2'), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.byType(ModalBarrier), findsOneWidget); // pushed route
  });
}
