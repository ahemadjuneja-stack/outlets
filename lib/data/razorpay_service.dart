import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';

/// Razorpay subscription integration - CODE READY FOR SETUP.
///
/// Setup steps:
///   1. Create the subscription plan in the Razorpay dashboard
///      (Subscriptions -> Plans) and copy its id into [kSubscriptionId].
///   2. Copy your Razorpay Key Id (Settings -> API Keys) into [kKeyId].
///      Use the TEST key first, then switch to LIVE.
///   3. Set up a Razorpay WEBHOOK (Dashboard -> Settings -> Webhooks)
///      pointing at a small Cloud Function that verifies the signature
///      and activates `vendors/{uid}/account/main` with the Admin SDK.
///
/// SECURITY (since v1.0.23): the Firestore rules no longer allow the
/// CLIENT to write subscription fields (isActive / expiryDate / plan).
/// The client-side success callback alone can NOT activate an account
/// any more - only the verified webhook (or the admin console) can.
/// [openSubscription] therefore reports a successful checkout and the
/// account is activated server-side within a few minutes.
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
  static bool _listenersAttached = false;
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
      onError?.call('Online renewal is not available yet. Please contact support to renew.');
      return;
    }
    _pendingUid = uid;
    _onSuccess = onSuccess;
    _onError = onError;

    _razorpay ??= Razorpay();
    // Listeners are registered exactly once for the singleton instance:
    // registering on every open() stacked duplicate handlers, so one
    // payment success fired the callbacks (and the Firestore trail
    // write) multiple times.
    if (!_listenersAttached) {
      _razorpay!.on(Razorpay.EVENT_PAYMENT_SUCCESS, _handleSuccess);
      _razorpay!.on(Razorpay.EVENT_PAYMENT_ERROR, _handleError);
      _razorpay!.on(Razorpay.EVENT_EXTERNAL_WALLET, _handleExternalWallet);
      _listenersAttached = true;
    }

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
      // Never surface the raw exception to the vendor - log it for
      // debugging (debug builds only) and show a clean message.
      debugPrint('[razorpay] open failed: $e');
      onError?.call('Could not open the payment checkout. Please try again.');
    }
  }

  /// Removes the event listeners (call when the screen is disposed).
  static void clear() {
    _razorpay?.clear();
  }

  static void _handleSuccess(PaymentSuccessResponse response) {
    final uid = _pendingUid;
    if (uid != null) {
      _recordPayment(uid, response.paymentId);
    }
    _onSuccess?.call();
  }

  static void _handleError(PaymentFailureResponse response) {
    _onError?.call('Payment failed. ${response.message ?? 'Please try again.'}');
  }

  static void _handleExternalWallet(ExternalWalletResponse response) {
    _onError?.call('External wallet selected: ${response.walletName}');
  }

  /// Records the payment attempt on the account doc (read-only for the
  /// vendor, visible to the admin console / webhook).
  ///
  /// The actual ACTIVATION (isActive / expiryDate / plan) is done
  /// server-side by the Razorpay webhook after signature verification -
  /// the client success callback is not trusted for that, and the
  /// Firestore rules (v1.0.23+) block client writes to those fields.
  /// Duplicate guard: if the account is already active well past the
  /// payment window (25+ days left), the write is skipped so a repeated
  /// callback can never double-process.
  static Future<void> _recordPayment(String uid, String? paymentId) async {
    try {
      final now = DateTime.now().millisecondsSinceEpoch;
      final ref = FirebaseFirestore.instance.doc('vendors/$uid/account/main');

      // Duplicate / stale-callback guard: nothing to do when the
      // subscription is already active with plenty of time left.
      final snap = await ref.get();
      if (snap.exists) {
        final isActive = snap.data()?['isActive'] == true;
        final expiry = ((snap.data()?['expiryDate'] as num?) ?? 0).toInt();
        if (isActive && expiry > now + (kPlanDays - 5) * 24 * 3600 * 1000) {
          return; // Already activated - ignore the duplicate callback.
        }
      }

      // PaymentId trail only (allowed by rules); subscription fields
      // are intentionally NOT written from the client.
      await ref.set({
        if (paymentId != null) 'lastPaymentId': paymentId,
        'lastPaymentAt': now,
      }, SetOptions(merge: true));
    } on FirebaseException catch (e) {
      // Expected on the locked-down rules if a webhook is not set up
      // yet: the payment itself still succeeded at Razorpay.
      debugPrint('[razorpay] record failed (${e.code})');
      _onError?.call(
          'Payment received. Your subscription will be activated in a few '
          'minutes - if it is not, contact support with your payment '
          'confirmation.');
    } catch (_) {
      debugPrint('[razorpay] record failed (offline?)');
      _onError?.call(
          'Payment received. Your subscription will be activated in a few '
          'minutes - if it is not, contact support with your payment '
          'confirmation.');
    }
  }
}
