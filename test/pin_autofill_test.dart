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

Widget _host() => ChangeNotifierProvider<AuthProvider>.value(
      value: AuthProvider(),
      child: const MaterialApp(
        home: PinGate(title: 'Orders', child: _SecretArea()),
      ),
    );

/// The PIN field must NEVER be fillable by the device's password
/// manager: the field is marked as a oneTimeCode (OTP-style) input so
/// autofill services neither save the PIN nor silently refill it - the
/// reported bug was "reopen the app -> 4 dots pre-filled -> anyone can
/// tap Unlock". Unlocking still requires the CORRECT 4-digit PIN.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    PinService.clock = DateTime.now;
    await PinService.I.clearPin();
    await PinService.I.load();
  });

  testWidgets(
      'the unlock field starts EMPTY and is marked oneTimeCode '
      '(no password-manager save / autofill)', (tester) async {
    await PinService.I.setPin('4321');
    PinService.I.lock();
    await tester.pumpWidget(_host());
    await tester.pumpAndSettle();

    expect(find.text('Enter PIN'), findsOneWidget);

    final fields = find.byType(TextField);
    expect(fields, findsOneWidget);
    final field = tester.widget<TextField>(fields);
    expect(field.controller?.text, '',
        reason: 'the PIN field must start EMPTY - no pre-filled dots');
    expect(field.autofillHints, contains(AutofillHints.oneTimeCode),
        reason: 'OTP-style hint stops password managers saving the PIN');
    expect(field.autocorrect, isFalse);
    expect(field.enableSuggestions, isFalse);
  });

  testWidgets('unlocking with an empty / short / wrong PIN fails; only '
      'the correct PIN opens the area', (tester) async {
    await PinService.I.setPin('4321');
    PinService.I.lock();
    await tester.pumpWidget(_host());
    await tester.pumpAndSettle();

    // 1) Unlock with NOTHING typed: refused, still locked.
    await tester.tap(find.text('Unlock'));
    await tester.pumpAndSettle();
    expect(find.text('Enter PIN'), findsOneWidget);
    expect(find.text('SECRET AREA'), findsNothing);

    // 2) Unlock with a WRONG PIN: refused, the field clears itself.
    await tester.enterText(find.byType(TextField), '9999');
    await tester.tap(find.text('Unlock'));
    await tester.pumpAndSettle();
    expect(find.text('Wrong PIN - try again'), findsOneWidget);
    expect(find.text('SECRET AREA'), findsNothing);

    // 3) The CORRECT PIN unlocks.
    await tester.enterText(find.byType(TextField), '4321');
    await tester.tap(find.text('Unlock'));
    await tester.pumpAndSettle();
    expect(find.text('SECRET AREA'), findsOneWidget);
  });

  testWidgets('backgrounding clears any text in the PIN field '
      '(a password-manager fill never survives a restart)', (tester) async {
    await PinService.I.setPin('4321');
    await tester.pumpWidget(_host());
    await tester.pumpAndSettle();
    expect(PinService.I.isUnlocked, isTrue); // setPin unlocks this run

    // Background + resume: the lock re-arms and the field is EMPTY.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('Enter PIN'), findsOneWidget);
    expect(PinService.I.isUnlocked, isFalse);

    // Simulate a password manager having silently filled the field
    // while the app was in the background (the reported bug: 4 dots).
    await tester.enterText(find.byType(TextField), '9999');
    final filled = tester.widget<TextField>(find.byType(TextField));
    expect(filled.controller?.text, '9999');

    // Background + resume AGAIN: whatever was in the field is wiped -
    // coming back always shows a FRESH, empty PIN field. (Full Android
    // lifecycle chain: inactive -> hidden -> paused, then back.)
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller?.text, '',
        reason: 'a backgrounded password-manager fill must be wiped');
    expect(find.text('SECRET AREA'), findsNothing); // still locked

    // And the wipe does not make the gate weaker: the correct PIN still
    // opens it.
    await tester.enterText(find.byType(TextField), '4321');
    await tester.tap(find.text('Unlock'));
    await tester.pumpAndSettle();
    expect(find.text('SECRET AREA'), findsOneWidget);
  });
}
