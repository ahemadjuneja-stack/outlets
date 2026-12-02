import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_theme.dart';
import '../state/auth_provider.dart';
import '../widgets/common.dart';

/// Prominent white "Continue with Google" button - the ONLY entry action
/// on the welcome screen (dark theme => a bright button reads as the main
/// action without breaking the aesthetic).
class _GoogleButton extends StatelessWidget {
  final bool busy;
  final VoidCallback onPressed;
  const _GoogleButton({required this.busy, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      onPressed: busy ? null : onPressed,
      style: OutlinedButton.styleFrom(
        backgroundColor: Colors.white,
        foregroundColor: const Color(0xFF20242B),
        side: BorderSide.none,
        padding: const EdgeInsets.symmetric(vertical: 16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      icon: busy
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Text('G', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
      label: Text(
        busy ? 'Signing in with Google...' : 'Continue with Google',
        style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800),
      ),
    );
  }
}

/// Google-only welcome screen.
///
/// One button, one tap: Google's account picker opens, the vendor signs in
/// with their Google ID and lands straight in the app.
/// - Returning vendor: the same Google account gives the same Firebase UID,
///   so their saved catalogue / orders / godown data comes back automatically
///   (local cache is kept for the same vendor and cloud sync refreshes it).
/// - New vendor: the account is created on first sign-in - no password, no
///   email verification, no setup gate.
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _google() async {
    // A cancelled Google dialog is NOT an error - stay silent. Only
    // real failures (setup / network) surface a message.
    final err = await context.read<AuthProvider>().signInWithGoogle();
    if (err != null && mounted) _toast(err);
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: 32),
                // Brand lockup: animated cloud + "outlet" wordmark
                // (white + ice blue on transparent - sits perfectly on
                // the dark theme background).
                const BrandMark(height: 48),
                const SizedBox(height: 30),
                const Text(
                  'Welcome to OUTLET',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 10),
                const Text(
                  'Your catalogue, orders and godown in one place. Sign in with Google to continue.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 14.5, color: AppColors.textDim, height: 1.5),
                ),
                const SizedBox(height: 34),
                if (AuthProvider.firebaseInitError != null) ...[
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppColors.danger),
                    ),
                    child: const Text(
                      'Firebase is not configured yet. Replace android/app/google-services.json with your real Firebase file (see README), then rebuild.',
                      style: TextStyle(fontSize: 14, color: AppColors.danger, height: 1.4),
                    ),
                  ),
                  const SizedBox(height: 18),
                ],
                // The one and only way in.
                _GoogleButton(busy: auth.busy, onPressed: _google),
                const SizedBox(height: 16),
                const Text(
                  'Same Google ID = same outlet data. No password, no verification.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, color: AppColors.textDim, height: 1.5),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
