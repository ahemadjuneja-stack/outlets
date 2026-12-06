/// Legal / support constants.
///
/// The privacy policy is shown IN-APP (lib/screens/privacy_policy_screen.dart)
/// so vendors never leave the app to read it. The URL below is the public web
/// copy (docs/PRIVACY_POLICY.md) kept for the Play Console listing; keep the
/// in-app text and the public copy in sync when either changes.
class LegalLinks {
  LegalLinks._();

  static const String privacyPolicy =
      'https://github.com/ahemadjuneja-stack/outlets/blob/main/docs/PRIVACY_POLICY.md';

  /// Support contact for account-deletion requests that cannot be made
  /// in-app (shown inside the in-app privacy policy and used on the
  /// account-deletion flow).
  static const String supportEmail = 'ahemadjuneja@gmail.com';
}
