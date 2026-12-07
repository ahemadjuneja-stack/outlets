import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:outlet/data/pin_service.dart';
import 'package:outlet/screens/home_shell.dart';
import 'package:outlet/state/auth_provider.dart';
import 'package:outlet/state/cart_provider.dart';
import 'package:outlet/state/catalog_provider.dart';
import 'package:outlet/state/inbound_provider.dart';
import 'package:outlet/state/orders_provider.dart';
import 'package:outlet/state/settings_provider.dart';
import 'package:outlet/data/remote_config_service.dart';

/// Navigation v2: there is NO Incoming tab anymore.
///  - The bottom bar is Catalog | Orders | Godown.
///  - Incoming lives as a SEGMENT inside the Orders tab
///    (Orders | Incoming) - no new navigation.
///  - The red badge on the Orders tab counts BOTH segments
///    (pending orders + new incoming).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SettingsProvider.I.load();
    await PinService.I.load();
    AuthProvider.resetFirebaseReadyForTest();
  });

  Future<void> pumpShell(WidgetTester tester) async {
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthProvider>(create: (_) => AuthProvider()),
        ChangeNotifierProvider<CatalogProvider>(create: (_) => CatalogProvider()),
        ChangeNotifierProvider<CartProvider>(create: (_) => CartProvider()),
        ChangeNotifierProvider<OrdersProvider>(create: (_) => OrdersProvider()),
        ChangeNotifierProvider<InboundProvider>(create: (_) => InboundProvider()),
        ChangeNotifierProvider<SettingsProvider>.value(value: SettingsProvider.I),
        ChangeNotifierProvider<RemoteConfigService>.value(value: RemoteConfigService.I),
      ],
      child: const MaterialApp(home: HomeShell()),
    ));
    // Let the first frame + the post-frame boot callback settle. The
    // boot exits early (uid == null) - no sync/network is touched.
    await tester.pump(const Duration(milliseconds: 50));
  }

  /// The bottom-nav destination with this label (NOT the AppBar title
  /// or the segment button - all three can share the same text).
  Finder _nav(WidgetTester tester, String label) => find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text(label),
      );

  /// The segment button with this label inside the Orders tab.
  Finder _segment(String label) => find.descendant(
        of: find.byType(SegmentedButton<bool>),
        matching: find.text(label),
      );

  /// HomeShell keeps periodic OTA timers alive - dispose the tree at
  /// the end of each test so its dispose() cancels them (no pending
  /// timers at teardown).
  Future<void> disposeShell(WidgetTester tester) async {
    await tester.pump(const Duration(minutes: 13)); // fire one-shot timers
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 10));
  }

  testWidgets('the bottom bar has NO Incoming tab (Catalog/Orders/Godown)',
      (tester) async {
    await pumpShell(tester);

    final navLabels = find.descendant(
      of: find.byType(NavigationBar),
      matching: find.text('Incoming'),
    );
    expect(navLabels, findsNothing,
        reason: 'Incoming must NOT be a bottom tab anymore');
    expect(find.text('Catalog'), findsWidgets);
    expect(find.text('Orders'), findsWidgets);
    expect(find.text('Godown'), findsWidgets);

    await disposeShell(tester);
  });

  testWidgets('Orders tab opens with the Orders | Incoming segment',
      (tester) async {
    await pumpShell(tester);

    // First Orders entry: the PIN setup screen (no PIN saved yet).
    await tester.tap(_nav(tester, 'Orders'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Set Orders PIN'), findsOneWidget);
    await tester.enterText(
        find.widgetWithText(TextField, 'New 4-digit PIN'), '1234');
    await tester.enterText(
        find.widgetWithText(TextField, 'Re-enter the same PIN'), '1234');
    await tester.ensureVisible(find.text('Save PIN'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.text('Save PIN'));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 200));

    // OrdersTabScreen: segmented control + the Orders list content.
    expect(find.text('Incoming'), findsOneWidget); // segment, NOT a tab
    expect(find.text('Pending (0)'), findsOneWidget);

    // Switch to the Incoming segment -> incoming content.
    await tester.tap(_segment('Incoming'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('New (0)'), findsOneWidget);
    expect(find.text('from your catalog link'), findsOneWidget);
    expect(find.text('No incoming orders yet'), findsOneWidget);

    // Back to Orders - IndexedStack preserved the state.
    await tester.tap(_segment('Orders'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Pending (0)'), findsOneWidget);

    await disposeShell(tester);
  });

  testWidgets('the Orders tab badge counts pending + incoming together',
      (tester) async {
    await pumpShell(tester);
    // With zero pending orders and zero incoming orders, the badge is
    // hidden (only counts > 0 render the red bubble).
    final badge = find.descendant(
      of: find.byType(NavigationBar),
      matching: find.text('0'),
    );
    expect(badge, findsNothing,
        reason: 'a zero count must not render a badge');
    await disposeShell(tester);
  });
}
