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

  /// Customer data note shown on the Share Catalog Link screen. Kept in
  /// sync with docs/PRIVACY_POLICY.md ("Customer orders via shared
  /// catalog links"): a shared link carries the customer's name, shop,
  /// city, mobile number and order note to the vendor only; the link
  /// has NO expiry (it works until the vendor revokes or replaces it,
  /// which also deletes the published catalog photos) and the order
  /// stays with the vendor's order history.
  static const String shareCatalogPrivacy =
      'Privacy: customers who order through a shared link only send their '
      'name, shop name, city, mobile number and order note to the vendor. '
      'The link never expires and works until you revoke or replace it '
      '(revoking also deletes its published catalog photos); the order '
      'stays in the vendor\u2019s order history.';
}
