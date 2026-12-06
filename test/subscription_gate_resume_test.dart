import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:outlet/screens/subscription_gate.dart';
import 'package:outlet/state/auth_provider.dart';

/// A child whose dispose we count: if the subscription gate ever unmounts
/// it (spinner on resume - the old bug), the vendor's workspace state
/// (open screen, cart, scroll position) is destroyed with it.
class _WorkspaceProbe extends StatefulWidget {
  const _WorkspaceProbe();
  @override
  State<_WorkspaceProbe> createState() => _WorkspaceProbeState();
}

class _WorkspaceProbeState extends State<_WorkspaceProbe> {
  static int disposals = 0;

  @override
  void initState() {
    super.initState();
    disposals = 0;
  }

  @override
  void dispose() {
    disposals++;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      const Scaffold(body: Center(child: Text('WORKSPACE')));
}

/// The vendor's cached "last server check", as the gate persists it.
String _cachedCheck(int now, {required bool allowed, int expiryDays = 7}) =>
    jsonEncode(<String, dynamic>{
      'uid': 'vendor1',
      'allowed': allowed,
      'checkedAt': now,
      'expiryDate': now + (expiryDays * 24 * 3600 * 1000),
      'plan': 'trial',
    });

Future<void> _pumpGate(WidgetTester tester, AuthProvider auth) async {
  await tester.pumpWidget(
    ChangeNotifierProvider<AuthProvider>.value(
      value: auth,
      child: const MaterialApp(
        home: SubscriptionGate(child: _WorkspaceProbe()),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Offline-first environment: no Firebase in the test VM, so every
  // server check falls back to the cached last result - exactly the
  // code path a resume takes when the phone has no internet.
  setUp(() {
    final now = DateTime.now().millisecondsSinceEpoch;
    SharedPreferences.setMockInitialValues({
      'cached_uid': 'vendor1',
      'db_owner_uid': 'vendor1',
      'subscription_last_server_check': _cachedCheck(now, allowed: true),
    });
  });

  testWidgets(
      'app resume does NOT rebuild the workspace (no spinner, no state loss)',
      (tester) async {
    final auth = AuthProvider();
    await auth.restore();
    await _pumpGate(tester, auth);
    expect(find.text('WORKSPACE'), findsOneWidget,
        reason: 'offline grace should have let the vendor in');

    // Background the app and come back (still offline, cache still valid).
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();

    // The whole point of the fix: the child subtree was never unmounted,
    // so HomeShell's state (open screen, cart, scroll) survives.
    expect(_WorkspaceProbeState.disposals, 0,
        reason: 'the old code showed a spinner on resume and disposed '
            'HomeShell');
    expect(find.text('WORKSPACE'), findsOneWidget);
  });

  testWidgets(
      'a resume re-check that finds a REAL block does switch the screen',
      (tester) async {
    final auth = AuthProvider();
    await auth.restore();
    await _pumpGate(tester, auth);
    expect(find.text('WORKSPACE'), findsOneWidget);

    // The subscription really expires while the vendor is away: the
    // cached last server result now says "not allowed".
    final now = DateTime.now().millisecondsSinceEpoch;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('subscription_last_server_check',
        _cachedCheck(now, allowed: false));

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();

    expect(find.text('WORKSPACE'), findsNothing);
    expect(find.text('Subscription Inactive'), findsOneWidget);
    expect(_WorkspaceProbeState.disposals, 1,
        reason: 'the workspace is only now (correctly) disposed');
  });
}
