import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:outlet/data/pin_service.dart';
import 'package:outlet/state/auth_provider.dart';
import 'package:outlet/widgets/pin_gate.dart';

class _SecretArea extends StatelessWidget {
  const _SecretArea();
  @override
  Widget build(BuildContext context) =>
      const Scaffold(body: Center(child: Text('SECRET AREA')));
}

Widget _host(AuthProvider auth) =>
    ChangeNotifierProvider<AuthProvider>.value(
      value: auth,
      child: const MaterialApp(
        home: PinGate(title: 'Test', child: _SecretArea()),
      ),
    );

/// PIN gate behaviour after the PIN security changes:
///   1. Backgrounding the app re-arms the PIN - coming back asks for it.
///   2. "Forgot your PIN" only resets after a successful Google
///      re-verification; without it the PIN stays in place.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    PinService.clock = DateTime.now;
    await PinService.I.clearPin();
    await PinService.I.load();
  });

  testWidgets('coming back from the background asks for the PIN again',
      (tester) async {
    await PinService.I.setPin('1234'); // a PIN exists, unlocked this run
    final auth = AuthProvider();
    await tester.pumpWidget(_host(auth));
    await tester.pumpAndSettle();

    expect(PinService.I.isUnlocked, isTrue);
    expect(find.text('SECRET AREA'), findsOneWidget);

    // The vendor backgrounds the app...
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    // ...and comes back:
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();

    // Coming back: the PIN is asked for again.
    expect(PinService.I.isUnlocked, isFalse, reason: 'the lock re-armed');
    expect(find.text('SECRET AREA'), findsNothing);
    expect(find.text('Enter PIN'), findsOneWidget);

    // The correct PIN unlocks the protected area again.
    await tester.enterText(find.byType(TextField), '1234');
    await tester.tap(find.text('Unlock'));
    await tester.pumpAndSettle();
    expect(find.text('SECRET AREA'), findsOneWidget);
  });

  testWidgets(
      'Forgot PIN does NOT reset the PIN without a successful Google '
      'verification', (tester) async {
    await PinService.I.setPin('1234');
    PinService.I.lock(); // show the unlock view
    final auth = AuthProvider();
    await tester.pumpWidget(_host(auth));
    await tester.pumpAndSettle();

    expect(find.text('SECRET AREA'), findsNothing); // locked

    await tester.tap(find.text('Forgot your PIN?'));
    await tester.pumpAndSettle();

    // The new flow demands Google verification (no sign-out option).
    expect(find.text('Verify with Google'), findsOneWidget);
    expect(find.textContaining('verify with Google'), findsOneWidget);

    await tester.tap(find.text('Verify with Google'));
    await tester.pumpAndSettle();

    // In the test VM Google verification cannot succeed (no platform
    // channels) -> the PIN must survive untouched.
    expect(PinService.I.hasPin, isTrue,
        reason: 'the PIN may only be cleared after Google verified');
    expect(find.textContaining('Google verification failed'),
        findsOneWidget);
  });
}
