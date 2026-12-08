import 'package:flutter/material.dart';

import '../app_theme.dart';
import '../config/legal.dart';

/// In-app privacy policy. The full policy text lives in the app so
/// vendors can read it without leaving OUTLET (no external browser or
/// repository link). It documents what OUTLET collects, where it is
/// stored, how long it is kept, and exactly how it can be deleted.
///
/// Keep the wording in sync with docs/PRIVACY_POLICY.md (the public
/// copy) when either changes.
class PrivacyPolicyScreen extends StatelessWidget {
  const PrivacyPolicyScreen({super.key});

  static const _updated = '7 December 2026';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Privacy Policy')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 34),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('OUTLET Privacy Policy',
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
            const SizedBox(height: 6),
            Text('Last updated: $_updated',
                style: const TextStyle(fontSize: 13.5, color: AppColors.textDim)),
            const SizedBox(height: 16),
            const _Body(
              'OUTLET is a catalog, order-taking and inventory app for shops and '
              'vendors. This policy explains what information OUTLET handles, why '
              'it is needed, where it is stored, and how you can delete it at any '
              'time. It applies to the OUTLET app for Android.',
            ),
            const _Section('1. Information you enter'),
            const _Body(
              'OUTLET stores the business information you provide when you set up '
              'your outlet (business name, city and phone number), the products '
              'you add (names, prices, variants, quantities, categories and '
              'photos you choose) and the orders you record (customer name, shop '
              'name, city, address, mobile number, order items and notes). This '
              'information is stored on your phone and, when you are signed in, '
              'synced to your own private cloud space. It belongs to your '
              'business and is used only to provide the service.',
            ),
            const _Section('2. Account information'),
            const _Body(
              'Sign-in is handled by Google through Firebase Authentication. '
              'When you sign in, Google shares your name, email address and '
              'profile photo URL with OUTLET. Your email address is stored with '
              'your vendor account so you and your distributor can identify the '
              'account. OUTLET never sees or stores your Google password.',
            ),
            const _Section('3. What OUTLET does not collect'),
            const _Body(
              'OUTLET does not access your contacts, SMS, call logs, precise '
              'location or advertising identifiers, and it does not read your '
              'photo gallery in the background. Photos are opened only through '
              'the Android system picker when you explicitly add or replace a '
              'product photo. OUTLET contains no advertising SDKs and does not '
              'sell any information.',
            ),
            const _Section('4. Storage and sync'),
            const _Body(
              'Your catalog, orders and profile are stored offline on your '
              'device first, and synced to Google Cloud Firestore in a private '
              'per-account space. Access is enforced by security rules so one '
              'vendor cannot read another vendor\u2019s data. Photos remain on '
              'your device; a compressed copy may be uploaded for syncing.',
            ),
            const _Section('5. Crash reports'),
            const _Body(
              'OUTLET uses Firebase Crashlytics to receive crash and error '
              'reports (app version, device model, operating system and the part '
              'of the app where the error occurred). These reports are used '
              'only to fix problems. They are not used for advertising and are '
              'not sold to anyone. Crashlytics retains reports for up to 90 '
              'days.',
            ),
            const _Section('6. Data retention'),
            const _Body(
              'Your data stays in your cloud space for as long as your account '
              'exists. Orders are kept for 30 days in the app history and are '
              'then cleaned up on the device; synced copies remain in the cloud '
              'until the account is deleted. Shared catalog links do not '
              'expire; the photos published for a link are deleted from '
              'storage when you revoke or replace the link, and orders placed '
              'through links stay with your order history.',
            ),
            const _Section('6a. Customer orders via shared catalog links'),
            const _Body(
              'When you share a catalog link, your customers can order without '
              'an account. They enter only their name, shop name, city, mobile '
              'number and an optional note, and this information is sent to '
              'you (the vendor) with their order. Customers do not need to '
              'sign in and cannot see any other vendor data. The link never '
              'expires - it works until you revoke it or replace it with a '
              'new one - and the order is kept as part of your order history. ',
            ),
            const _Section('7. Deleting your account and data'),
            const _Body(
              'You can delete your account from the app at any time: open '
              'Settings, tap Account & data, then Delete account and confirm. '
              'The app re-verifies your Google account, permanently deletes '
              'your profile, catalog, orders, line items, devices and photos '
              'from the cloud, wipes the local database and photos on the '
              'device, and then deletes your login. Deletion is permanent and '
              'cannot be undone. If you cannot open the app, contact '
              'support from the Google account you signed in with and request '
              'deletion; requests are handled within 30 days.',
            ),
            const _Section('8. Trial eligibility record'),
            const _Body(
              'Each email address can receive the free 30-day trial only once. '
              'To enforce this fairly, OUTLET keeps a minimal eligibility '
              'record consisting of your login email, the account id and the '
              'date the trial was claimed. This record is not deleted when the '
              'account is deleted, so the same email cannot claim a second '
              'free trial by deleting the account and signing in again. It '
              'contains no business, catalog or order data. To have it reviewed '
              'or removed, contact support from the Google account it belongs '
              'to.',
            ),
            const _Section('9. Security'),
            const _Body(
              'Data in transit and at rest is protected by Google\'s '
              'infrastructure, and every request is checked by security rules '
              'that restrict access to your own account space. We recommend '
              'keeping a screen lock on your phone and using the in-app PIN to '
              'protect Settings, Inventory and Orders screens while a customer '
              'is holding the device.',
            ),
            const _Section('10. Children'),
            const _Body(
              'OUTLET is a business tool and is not directed to children under '
              '13.',
            ),
            const _Section('11. Changes to this policy'),
            const _Body(
              'If this policy changes materially, the "Last updated" date above '
              'will change and the updated policy will replace this one. '
              'Continuing to use OUTLET after a change means you accept the '
              'updated policy.',
            ),
            const _Section('12. Contact'),
            const _Body(
              'For privacy questions, account deletion requests or a copy of '
              'your data, contact ${LegalLinks.supportEmail} from the Google '
              'account you use with OUTLET.',
            ),
          ],
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section(this.title);
  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 22, bottom: 8),
      child: Text(title,
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.accent)),
    );
  }
}

class _Body extends StatelessWidget {
  const _Body(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: const TextStyle(fontSize: 14.5, color: AppColors.text, height: 1.55),
    );
  }
}
