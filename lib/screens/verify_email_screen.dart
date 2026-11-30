import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_theme.dart';
import '../state/auth_provider.dart';

/// Blocking gate shown at the app root while the signed-in email is still
/// unverified. This is what stops fake emails: the verification link only
/// arrives at a real inbox, and until it is tapped nothing in the app is
/// usable.
class VerifyEmailScreen extends StatefulWidget {
  const VerifyEmailScreen({super.key});

  @override
  State<VerifyEmailScreen> createState() => _VerifyEmailScreenState();
}

class _VerifyEmailScreenState extends State<VerifyEmailScreen> {
  bool _checking = false;
  bool _resending = false;
  DateTime _lastSent = DateTime.fromMillisecondsSinceEpoch(0);

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _resend() async {
    // Local 60s cooldown so rapid taps do not spam Firebase
    // (too-many-requests lockouts last much longer).
    if (DateTime.now().difference(_lastSent).inSeconds < 60) {
      _toast('Please wait a minute before resending');
      return;
    }
    setState(() => _resending = true);
    final err = await context.read<AuthProvider>().resendVerification();
    if (!mounted) return;
    setState(() => _resending = false);
    if (err != null) {
      _toast(err);
    } else {
      _lastSent = DateTime.now();
      _toast('Verification email sent again');
    }
  }

  Future<void> _check() async {
    setState(() => _checking = true);
    final ok = await context.read<AuthProvider>().checkVerification();
    if (!mounted) return;
    setState(() => _checking = false);
    if (!ok) _toast('Email is still not verified. Tap the link in your inbox first.');
    // When ok, needsEmailVerification flips false and the root gate
    // opens the app by itself.
  }

  Future<void> _switchAccount() async {
    await context.read<AuthProvider>().signOut();
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final email = auth.email ?? 'your email';
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 30, vertical: 28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: 18),
                Container(
                  alignment: Alignment.center,
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.mark_email_unread_outlined,
                      size: 52, color: AppColors.accent),
                ),
                const SizedBox(height: 26),
                const Text(
                  'Verify your email',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 12),
                Text(
                  'We sent a verification link to\n$email\n\nTap that link, then press the button below to start using OUTLET.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 15.5, height: 1.55, color: AppColors.textDim),
                ),
                const SizedBox(height: 10),
                Text(
                  'Wrong email or no inbox access? Use a different email to register.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 13, height: 1.4, color: AppColors.textDim),
                ),
                const SizedBox(height: 26),
                FilledButton.icon(
                  onPressed: _checking ? null : _check,
                  icon: _checking
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                              color: AppColors.onAccent, strokeWidth: 3),
                        )
                      : const Icon(Icons.verified_outlined),
                  label: Text(
                    _checking ? 'Checking...' : "I've tapped the link",
                    style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800),
                  ),
                ),
                const SizedBox(height: 12),
                TextButton.icon(
                  onPressed: _resending ? null : _resend,
                  icon: _resending
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2.5),
                        )
                      : const Icon(Icons.send_outlined, size: 19),
                  label: const Text('Resend email',
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                ),
                const SizedBox(height: 6),
                TextButton(
                  onPressed: _resending || _checking ? null : _switchAccount,
                  child: const Text(
                    'Use a different account',
                    style: TextStyle(fontSize: 14.5, color: AppColors.textDim),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
