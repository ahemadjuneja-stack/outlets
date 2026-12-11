import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:outlet/main.dart';
import 'package:outlet/data/sync_service.dart';
import 'package:outlet/screens/home_shell.dart';
import 'package:outlet/screens/login_screen.dart';
import 'package:outlet/state/auth_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// v2 offline-first startup: NO SplashScreen, NO spinner.
///  - A returning vendor (cached session) lands STRAIGHT on HomeShell
///    with their local data - Firebase/auth restore runs in background.
///  - A fresh install sees the minimal brand placeholder exactly once
///    (no CircularProgressIndicator) and then the login screen.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    AuthProvider.resetFirebaseReadyForTest();
  });

  /// Dispose whatever root is mounted so no OTA timer survives the test
  /// (HomeShell.dispose cancels its periodic update timer). HomeShell also
  /// attaches the global sync engine as soon as auth resolves, so stop it
  /// too: otherwise its periodic/watchdog timers outlive the widget tree.
  Future<void> disposeRoot(WidgetTester tester) async {
    await tester.pump(const Duration(minutes: 13)); // fire one-shot timers
    await tester.pumpWidget(const SizedBox.shrink());
    // Auth may have resolved during the pump above and attached the sync
    // engine: stop its periodic/watchdog timers before the test ends.
    SyncService.I.detach();
    await tester.pump(const Duration(milliseconds: 10));
  }

  testWidgets('a returning vendor opens the workspace IMMEDIATELY (no loader)',
      (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'cached_uid': 'vendor-1',
    });
    await tester.pumpWidget(const OutletApp(cachedUid: 'vendor-1'));
    // First frames: the workspace is already on screen.
    await tester.pump(const Duration(milliseconds: 30));

    expect(find.byType(HomeShell), findsOneWidget,
        reason: 'HomeShell opens on the first frames - offline-first');
    expect(find.byType(CircularProgressIndicator), findsNothing,
        reason: 'no startup spinner may exist');
    expect(find.byType(LoginScreen), findsNothing,
        reason: 'the vendor is already signed in (cached session)');

    await disposeRoot(tester);
  });

  testWidgets('a fresh install shows the minimal brand placeholder ONCE',
      (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await tester.pumpWidget(const OutletApp(cachedUid: null));
    await tester.pump(const Duration(milliseconds: 30));

    // The placeholder is brand-only: no spinner, no login form yet.
    expect(find.byType(CircularProgressIndicator), findsNothing);
    // Auth is still restoring (Firebase init is a no-op in the VM, but
    // the completer only resolves through markFirebaseReady) - the
    // placeholder stays until restore() finishes.
    expect(find.byType(LoginScreen), findsNothing,
        reason: 'restore() has not resolved yet - placeholder shows');
    await disposeRoot(tester);
  });

  testWidgets('after restore() resolves, the login screen takes over',
      (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await tester.pumpWidget(const OutletApp(cachedUid: null));
    await tester.pump(const Duration(milliseconds: 30));

    // Simulate Firebase init finishing while the UI is live.
    AuthProvider.markFirebaseReady();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byType(LoginScreen), findsOneWidget,
        reason: 'a fresh install (no session) lands on the login screen');
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await disposeRoot(tester);
  });
}
