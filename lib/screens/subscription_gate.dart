import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_theme.dart';
import '../data/razorpay_service.dart';
import '../data/remote_config_service.dart';
import '../state/auth_provider.dart';

/// Checks vendors/{uid}/account/main. If the subscription is inactive or
/// expired the app is blocked with a clear renewal screen (Razorpay
/// integration point for the future). Offline users are let through so
/// daily work never stops.
class SubscriptionGate extends StatefulWidget {
  final Widget child;
  const SubscriptionGate({super.key, required this.child});

  @override
  State<SubscriptionGate> createState() => _SubscriptionGateState();
}

class _SubscriptionGateState extends State<SubscriptionGate> {
  bool _checking = true;
  bool _allowed = true;
  Map<String, dynamic>? _account;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  Future<void> _check() async {
    setState(() => _checking = true);
    final uid = context.read<AuthProvider>().uid;
    if (uid == null) {
      setState(() {
        _checking = false;
        _allowed = false;
      });
      return;
    }
    var allowed = true;
    Map<String, dynamic>? account;
    try {
      final snap = await FirebaseFirestore.instance
          .doc('vendors/$uid/account/main')
          .get(const GetOptions(source: Source.server));
      if (snap.exists) {
        account = snap.data();
        final isActive = account?['isActive'] == true;
        final expiry = ((account?['expiryDate'] as num?) ?? 0).toInt();
        final expired = expiry > 0 && expiry < DateTime.now().millisecondsSinceEpoch;
        allowed = isActive && !expired;
      }
    } catch (_) {
      // Offline or unreachable: keep the vendor working.
    }
    if (mounted) {
      setState(() {
        _account = account;
        _allowed = allowed;
        _checking = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_checking) {
      return const Scaffold(
        backgroundColor: AppColors.bg,
        body: Center(child: CircularProgressIndicator(color: AppColors.accent)),
      );
    }
    if (_allowed) return widget.child;
    return _BlockedView(account: _account, onRetry: _check);
  }
}

class _BlockedView extends StatelessWidget {
  final Map<String, dynamic>? account;
  final Future<void> Function() onRetry;

  const _BlockedView({required this.account, required this.onRetry});

  String get _expiryText {
    final expiry = ((account?['expiryDate'] as num?) ?? 0).toInt();
    if (expiry <= 0) return '-';
    final d = DateTime.fromMillisecondsSinceEpoch(expiry);
    return '${d.day}/${d.month}/${d.year}';
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.read<AuthProvider>();
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.workspace_premium_outlined, size: 72, color: AppColors.accent),
                const SizedBox(height: 22),
                const Text(
                  'Subscription Inactive',
                  style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 12),
                Text(
                  'Plan: ${account?['plan'] ?? '-'}    Expiry: $_expiryText',
                  style: const TextStyle(fontSize: 16, color: AppColors.textDim),
                ),
                const SizedBox(height: 16),
                const Text(
                  'Please contact your distributor to renew. In-app Razorpay payment is coming soon.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 15.5, color: AppColors.textDim, height: 1.5),
                ),
                const SizedBox(height: 30),
                // Razorpay subscription checkout - appears automatically
                // once real credentials are set in RazorpayService AND the
                // admin has turned the razorpay_enabled flag ON in Remote
                // Config (kill-switch for the whole payment gateway).
                if (RazorpayService.isConfigured &&
                    RemoteConfigService.I.razorpayEnabled) ...[
                  FilledButton.icon(
                    onPressed: () {
                      final uid = auth.uid;
                      if (uid == null) return;
                      RazorpayService.openSubscription(
                        uid: uid,
                        onSuccess: onRetry,
                        onError: (m) {
                          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
                        },
                      );
                    },
                    icon: const Icon(Icons.workspace_premium_outlined, size: 26),
                    label: const Text('Renew Online (Razorpay)'),
                  ),
                  const SizedBox(height: 12),
                ],
                FilledButton(
                  onPressed: () => onRetry(),
                  child: const Text('Check Again'),
                ),
                const SizedBox(height: 12),
                OutlinedButton(
                  onPressed: () => auth.signOut(),
                  child: const Text('Sign Out'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
