import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_theme.dart';
import '../state/auth_provider.dart';
import '../widgets/common.dart';
import 'register_screen.dart';

/// Prominent white "Continue with Google" button - the primary entry
/// action on the welcome screen (dark theme => a bright button reads
/// as the main action without breaking the aesthetic).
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

/// Vendor login: one-tap Google sign-in (primary), or classic
/// email + password. New vendors: register an account (name, owner,
/// city, phone, email - with email verification).
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _obscure = true;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _submit() async {
    final auth = context.read<AuthProvider>();
    final email = _email.text.trim();
    final pass = _password.text;

    if (email.isEmpty || pass.isEmpty) {
      _toast('Please enter email and password');
      return;
    }
    final err = await auth.signIn(email, pass);
    // Unverified accounts stay on the root Verify Email gate - the
    // message there tells the vendor to tap the link in their inbox.
    if (err != null) _toast(err);
  }

  Future<void> _google() async {
    // A cancelled Google dialog is NOT an error - stay silent. Only
    // real failures (setup / network) surface a message.
    final err = await context.read<AuthProvider>().signInWithGoogle();
    if (err != null && mounted) _toast(err);
  }

  Future<void> _forgotPassword() async {
    final email = _email.text.trim();
    if (email.isEmpty) {
      _toast('Enter your email first, then tap Forgot Password');
      return;
    }
    // Send the TRIMMED email (a trailing space used to pass the empty
    // check and then fail at Firebase with a confusing error).
    final err = await context.read<AuthProvider>().sendReset(email);
    if (err != null) {
      _toast(err);
    } else {
      _toast('Password reset email sent');
    }
  }

  void _register() {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const RegisterScreen()),
    );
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
                const SizedBox(height: 24),
                // Brand lockup: animated cloud + "outlet" wordmark
                // (white + ice blue on transparent - sits perfectly on
                // the dark theme background).
                const BrandMark(height: 46),
                const SizedBox(height: 26),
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
                // PRIMARY action: one-tap Google (both new and returning
                // vendors). Registered vendors fall straight into the
                // app; brand-new vendors get the business setup screen.
                _GoogleButton(busy: auth.busy, onPressed: _google),
                const SizedBox(height: 12),
                Text(
                  'Registered vendor? Sign in below with email and password. New here? Continue with Google above - you will set up your outlet in one step.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 13, color: AppColors.textDim, height: 1.5),
                ),
                const SizedBox(height: 20),
                Row(
                  children: [
                    const Expanded(child: Divider(color: AppColors.surface2)),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      child: Text('OR', style: TextStyle(fontSize: 13, color: AppColors.textDim)),
                    ),
                    const Expanded(child: Divider(color: AppColors.surface2)),
                  ],
                ),
                const SizedBox(height: 20),
                TextField(
                  controller: _email,
                  keyboardType: TextInputType.emailAddress,
                  style: const TextStyle(fontSize: 17),
                  decoration: const InputDecoration(
                    labelText: 'Email',
                    prefixIcon: Icon(Icons.mail_outline),
                  ),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _password,
                  obscureText: _obscure,
                  style: const TextStyle(fontSize: 17),
                  decoration: InputDecoration(
                    labelText: 'Password',
                    prefixIcon: const Icon(Icons.lock_outline),
                    suffixIcon: IconButton(
                      icon: Icon(_obscure ? Icons.visibility_off_outlined : Icons.visibility_outlined),
                      onPressed: () => setState(() => _obscure = !_obscure),
                    ),
                  ),
                ),
                const SizedBox(height: 26),
                FilledButton(
                  onPressed: auth.busy ? null : _submit,
                  child: auth.busy
                      ? const SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(color: AppColors.onAccent, strokeWidth: 3),
                        )
                      : const Text('Sign In'),
                ),
                const SizedBox(height: 14),
                TextButton(
                  onPressed: auth.busy ? null : _forgotPassword,
                  child: const Text('Forgot Password?', style: TextStyle(fontSize: 15.5)),
                ),
                const SizedBox(height: 10),
                TextButton(
                  onPressed: auth.busy ? null : _register,
                  child: const Text(
                    'New vendor? Create Account',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.accent),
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
