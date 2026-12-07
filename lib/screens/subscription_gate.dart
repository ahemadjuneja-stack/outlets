import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_theme.dart';
import '../state/auth_provider.dart';

/// Checks vendors/{uid}/account/main. A missing doc is NOT a free pass:
/// we try to create the 30-day trial, otherwise the vendor is blocked.
/// The last SERVER result is cached with a limited offline grace period,
/// so daily offline work continues without letting an expired account
/// stay in forever. Clock rollback is detected and never grants grace.
class SubscriptionGate extends StatefulWidget {
  final Widget child;
  const SubscriptionGate({super.key, required this.child});

  @override
  State<SubscriptionGate> createState() => _SubscriptionGateState();
}

class _SubscriptionGateState extends State<SubscriptionGate>
    with WidgetsBindingObserver {
  /// Last verified server result: uid, allowed, checkedAt, expiryDate, plan.
  static const String _cacheKey = 'subscription_last_server_check';

  /// Offline grace is short enough that an expired subscription cannot
  /// be used indefinitely by staying offline.
  static const Duration _grace = Duration(hours: 72);

  /// A device clock moved back by more than this is treated as rollback:
  /// no offline grace is granted (the vendor must reconnect).
  static const Duration _clockSkew = Duration(minutes: 5);

  bool _checking = false; // v2: NO startup spinner - the child shows now
  bool _allowed = true;
  Map<String, dynamic>? _account;
  String? _blockReason;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Coming back from the background: re-check with the server so a
    // renewal made on the web console takes effect quickly. SILENTLY -
    // never show the spinner again (see _check).
    if (state == AppLifecycleState.resumed) _check();
  }

  void _deny(String reason) {
    if (!mounted) return;
    setState(() {
      _allowed = false;
      _checking = false;
      _account = null;
      _blockReason = reason;
    });
  }

  static bool _isActive(Map<String, dynamic>? a, int now) {
    if (a == null || a['isActive'] != true) return false;
    final exp = ((a['expiryDate'] as num?) ?? 0).toInt();
    return exp > 0 && exp > now;
  }

  Future<void> _writeCache(
      String uid, bool allowed, Map<String, dynamic>? account, int now) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _cacheKey,
        jsonEncode(<String, dynamic>{
          'uid': uid,
          'allowed': allowed,
          'checkedAt': now,
          'expiryDate': ((account?['expiryDate'] as num?) ?? 0).toInt(),
          'plan': (account?['plan'] ?? '').toString(),
        }),
      );
    } catch (_) {}
  }

  Future<Map<String, dynamic>?> _readCache(String uid) async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_cacheKey);
      if (raw == null || raw.isEmpty) return null;
      final m = jsonDecode(raw) as Map<String, dynamic>;
      if (m['uid'] != uid) return null; // different vendor on this phone
      return m;
    } catch (_) {
      return null;
    }
  }

  bool _allowOffline(Map<String, dynamic>? c, int now) {
    if (c == null || c['allowed'] != true) return false;
    final checked = ((c['checkedAt'] as num?) ?? 0).toInt();
    // Clock rolled back? Never extend the grace in that case.
    if (checked > now + _clockSkew.inMilliseconds) return false;
    if (now - checked > _grace.inMilliseconds) return false;
    final exp = ((c['expiryDate'] as num?) ?? 0).toInt();
    return exp > now;
  }

  /// Re-checks the subscription.
  ///
  /// [showSpinner]: true ONLY for the manual "Check Again" button on
  /// the blocked screen. Startup and resume checks NEVER show a spinner
  /// (v2: the workspace is already visible and stays visible - the old
  /// startup spinner used to block the app behind a full-screen
  /// CircularProgressIndicator).
  Future<void> _check({bool showSpinner = false}) async {
    if (!mounted) return;
    if (showSpinner) setState(() => _checking = true);
    final auth = context.read<AuthProvider>();
    // Startup can beat auth restore (the workspace opens on local data
    // first). Wait briefly for the session to resolve instead of
    // denying while the uid is still null.
    var waited = 0;
    while (auth.restoring && mounted && waited < 6000) {
      await Future<void>.delayed(const Duration(milliseconds: 150));
      waited += 150;
      if (showSpinner && !mounted) return;
    }
    if (!mounted) return;
    final uid = auth.uid;
    if (uid == null) {
      if (!showSpinner) return; // keep the current screen; gate re-checks on resume
      _deny('Not signed in.');
      return;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    Map<String, dynamic>? account;
    bool allowed = false;

    try {
      final ref = FirebaseFirestore.instance.doc('vendors/$uid/account/main');
      var snap = await ref.get(const GetOptions(source: Source.server));
      if (!snap.exists) {
        // Missing account doc must create the trial or block - never
        // allow the app indefinitely on a doc that does not exist.
        final created = await auth.createTrialAccountIfMissing();
        if (!created) {
          _deny('Account not found. Check your connection and try again.');
          return;
        }
        snap = await ref.get(const GetOptions(source: Source.server));
      }
      if (!snap.exists) {
        _deny('Account not found. Check your connection and try again.');
        return;
      }
      account = snap.data();
      allowed = _isActive(account, now);
      await _writeCache(uid, allowed, account, now);
    } catch (_) {
      // Offline / unreachable: limited grace from the LAST server result.
      final cached = await _readCache(uid);
      allowed = _allowOffline(cached, now);
      if (!allowed) {
        _deny('Subscription could not be verified. Reconnect and tap Check Again.');
        return;
      }
      account = <String, dynamic>{
        'plan': cached?['plan'] ?? '-',
        'expiryDate': cached?['expiryDate'] ?? 0,
      };
    }

    if (mounted) {
      if (!showSpinner && allowed && _allowed && !_checking) {
        // Silent resume re-check, nothing the user can see changed:
        // skip setState entirely so the running app's subtree (cart,
        // scroll, open order) is never touched. (A real block goes
        // through _deny above / the setState path - the screen DOES
        // change when the account is actually blocked.)
        return;
      }
      setState(() {
        _account = account;
        _allowed = allowed;
        _blockReason = null;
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
    return _BlockedView(
      account: _account,
      reason: _blockReason,
      onRetry: () => _check(showSpinner: true),
    );
  }
}

class _BlockedView extends StatelessWidget {
  final Map<String, dynamic>? account;
  final String? reason;
  final Future<void> Function() onRetry;

  const _BlockedView({
    required this.account,
    required this.reason,
    required this.onRetry,
  });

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
                Text(
                  reason ?? 'Contact your distributor to renew your subscription.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 15.5, color: AppColors.textDim, height: 1.5),
                ),
                const SizedBox(height: 30),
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
