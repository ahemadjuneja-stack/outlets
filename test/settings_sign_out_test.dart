import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:outlet/state/auth_provider.dart';
import 'package:outlet/widgets/sign_out_tile.dart';

/// The Settings account control: it must show which Google account is
/// signed in and require a confirmation before signing out (a stray tap
/// must never end the session). Signing out deletes nothing - the cloud
/// data stays and the Login screen takes over.
class _FakeAuth extends AuthProvider {
  _FakeAuth(this._email);
  final String? _email;
  int signOutCalls = 0;

  @override
  String? get email => _email;

  @override
  Future<void> signOut() async {
    signOutCalls++;
    notifyListeners();
  }
}

void main() {
  testWidgets('shows the signed-in email and confirms before signing out',
      (tester) async {
    final auth = _FakeAuth('vendor@example.com');
    await tester.pumpWidget(
      ChangeNotifierProvider<AuthProvider>.value(
        value: auth,
        child: const MaterialApp(home: Scaffold(body: SignOutTile())),
      ),
    );

    expect(find.text('Sign out'), findsOneWidget);
    expect(find.textContaining('vendor@example.com'), findsOneWidget);

    // Open the confirmation, then CANCEL: nothing is signed out.
    await tester.tap(find.byKey(const ValueKey('sign-out-tile')));
    await tester.pumpAndSettle();
    expect(find.text('Sign out?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(auth.signOutCalls, 0);

    // Confirm this time: exactly one sign-out.
    await tester.tap(find.byKey(const ValueKey('sign-out-tile')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-sign-out')));
    await tester.pumpAndSettle();
    expect(auth.signOutCalls, 1);
  });
}
