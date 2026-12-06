import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:outlet/screens/privacy_policy_screen.dart';
import 'package:outlet/config/legal.dart';

void main() {
  testWidgets('privacy policy screen renders all key sections in-app',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(home: PrivacyPolicyScreen()));

    // Title + updated date
    expect(find.text('Privacy Policy'), findsOneWidget);
    expect(find.textContaining('Last updated:'), findsOneWidget);

    // Every numbered section is present and scrollable into view.
    final sections = [
      '1. Information you enter',
      '2. Account information',
      '3. What OUTLET does not collect',
      '4. Storage and sync',
      '5. Crash reports',
      '6. Data retention',
      '7. Deleting your account and data',
      '8. Trial eligibility record',
      '9. Security',
      '10. Children',
      '11. Changes to this policy',
      '12. Contact',
    ];
    for (final s in sections) {
      expect(find.text(s), findsOneWidget);
    }

    // The support contact is reachable from inside the policy.
    expect(find.textContaining(LegalLinks.supportEmail), findsOneWidget);

    // The in-app deletion path names the real UI entries.
    expect(find.textContaining('Settings'), findsWidgets);
    expect(find.textContaining('Delete account'), findsOneWidget);
  });
}
