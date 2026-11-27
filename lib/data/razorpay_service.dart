import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';

/// Razorpay subscription integration - CODE READY FOR SETUP.
///
/// Setup steps (once app security is finalized):
///   1. Create the subscription plan in the Razorpay dashboard
///      (Subscriptions -> Plans) and copy its id into [kSubscriptionId].
///   2. Copy your Razorpay Key Id (Settings -> API Keys) into [kKeyId].
///      Use the TEST key first, then switch to LIVE.
///   3. That's it - `openSubscription()` becomes active automatically
///      ([isConfigured] flips to true) and the "Renew Online" button
///      appears on the blocked subscription screen.
///
/// On successful payment the account doc
/// `vendors/{uid}/account/main` is activated for 30 days.
///
/// NOTE: a production setup should move the `key` to a backend and
/// verify the payment signature server-side (Razorpay webhooks) before
/// activating the account - that is exactly why this stays disabled
/// until "app security is finalized".
class RazorpayService {
  /// Razorpay Key Id. Replace with your real key to activate checkout.
  static const String kKeyId = 'rzp_test_REPLACE_WITH_YOUR_KEY';

  /// Razorpay subscription plan id (created in the Razorpay dashboard).
  static const String kSubscriptionId = 'plan_REPLACE_WITH_YOUR_PLAN_ID';

  static const int kPlanDays = 30;

  /// True once real credentials are filled in.
  static bool get isConfigured =>
      !kKeyId.contains('REPLACE') && !kSubscriptionId.contains('REPLACE');

  static Razorpay? _razorpay;
  static String? _pendingUid;
  static VoidCallback? _onSuccess;
  static void Function(String message)? _onError;

  /// Opens the Razorpay subscription checkout for this vendor account.
  /// [onSuccess] / [onError] report the outcome to the caller (the
  /// subscription screen then re-checks the account).
  static void openSubscription({
    required String uid,
    VoidCallback? onSuccess,
    void Function(String message)? onError,
  }) {
    if (!isConfigured) {
      onError?.call('Razorpay is not configured yet. Replace the key id in RazorpayService.');
      return;
    }
    _pendingUid = uid;
    _onSuccess = onSuccess;
    _onError = onError;

    _razorpay ??= Razorpay();
    _razorpay!.on(Razorpay.EVENT_PAYMENT_SUCCESS, _handleSuccess);
    _razorpay!.on(Razorpay.EVENT_PAYMENT_ERROR, _handleError);
    _razorpay!.on(Razorpay.EVENT_EXTERNAL_WALLET, _handleExternalWallet);

    var options = {
      'key': kKeyId,
      'subscription_id': kSubscriptionId, // subscription flow
      'name': 'OUTLET',
      'description': 'OUTLET subscription (30 days)',
      'theme': {'color': '#9CC2F5'},
      'prefill': {'email': '', 'contact': ''},
    };
    try {
      _razorpay!.open(options);
    } catch (e) {
      onError?.call('Could not open Razorpay checkout: $e');
    }
  }

  /// Removes the event listeners (call when the screen is disposed).
  static void clear() {
    _razorpay?.clear();
  }

  static void _handleSuccess(PaymentSuccessResponse response) {
    final uid = _pendingUid;
    if (uid != null) {
      _activateAccount(uid, response.paymentId);
    }
    _onSuccess?.call();
  }

  static void _handleError(PaymentFailureResponse response) {
    _onError?.call('Payment failed. ${response.message ?? ''}');
  }

  static void _handleExternalWallet(ExternalWalletResponse response) {
    _onError?.call('External wallet selected: ${response.walletName}');
  }

  /// Activates vendors/{uid}/account/main for [kPlanDays] days.
  /// Production note: the signature should be verified server-side
  /// (webhook) before this write is trusted.
  static Future<void> _activateAccount(String uid, String? paymentId) async {
    try {
      final now = DateTime.now().millisecondsSinceEpoch;
      await FirebaseFirestore.instance
          .doc('vendors/$uid/account/main')
          .set({
        'isActive': true,
        'expiryDate': now + kPlanDays * 24 * 3600 * 1000,
        'plan': 'online',
        'updatedAt': now,
        if (paymentId != null) 'lastPaymentId': paymentId,
      }, SetOptions(merge: true));
    } catch (_) {
      _onError?.call('Payment done, but the account could not be updated. Contact support.');
    }
  }
}
