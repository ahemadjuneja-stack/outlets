import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_theme.dart';
import '../state/auth_provider.dart';

/// Real vendor login (email + password). No demo mode.
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _registerMode = false;
  bool _obscure = true;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final auth = context.read<AuthProvider>();
    final email = _email.text.trim();
    final pass = _password.text;

    if (email.isEmpty || pass.isEmpty) {
      _toast('Please enter email and password');
      return;
    }
    if (_registerMode) {
      if (pass != _confirm.text) {
        _toast('Passwords do not match');
        return;
      }
      final err = await auth.register(email, pass);
      if (err != null) _toast(err);
    } else {
      final err = await auth.signIn(email, pass);
      if (err != null) _toast(err);
    }
  }

  Future<void> _forgotPassword() async {
    if (_email.text.trim().isEmpty) {
      _toast('Enter your email first, then tap Forgot Password');
      return;
    }
    final err = await context.read<AuthProvider>().sendReset(_email.text);
    if (err != null) {
      _toast(err);
    } else {
      _toast('Password reset email sent');
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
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
                Center(
                  child: Container(
                    width: 92,
                    height: 92,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: AppColors.accent, width: 5),
                    ),
                    alignment: Alignment.center,
                    child: const Text(
                      'O',
                      style: TextStyle(fontSize: 42, fontWeight: FontWeight.w900, color: AppColors.accent),
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                const Text(
                  'OUTLET',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 32, fontWeight: FontWeight.w900, letterSpacing: 5, color: AppColors.text),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Catalog  •  Godown  •  Orders',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 15, color: AppColors.textDim, letterSpacing: 1),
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
                if (_registerMode) ...[
                  const SizedBox(height: 16),
                  TextField(
                    controller: _confirm,
                    obscureText: _obscure,
                    style: const TextStyle(fontSize: 17),
                    decoration: const InputDecoration(
                      labelText: 'Confirm Password',
                      prefixIcon: Icon(Icons.lock_outline),
                    ),
                  ),
                ],
                const SizedBox(height: 26),
                FilledButton(
                  onPressed: auth.busy ? null : _submit,
                  child: auth.busy
                      ? const SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(color: AppColors.onAccent, strokeWidth: 3),
                        )
                      : Text(_registerMode ? 'Create Account' : 'Sign In'),
                ),
                const SizedBox(height: 14),
                TextButton(
                  onPressed: auth.busy ? null : _forgotPassword,
                  child: const Text('Forgot Password?', style: TextStyle(fontSize: 15.5)),
                ),
                const SizedBox(height: 6),
                TextButton(
                  onPressed: auth.busy
                      ? null
                      : () => setState(() {
                            _registerMode = !_registerMode;
                            _confirm.clear();
                          }),
                  child: Text(
                    _registerMode ? 'Already have an account? Sign In' : 'New vendor? Create Account',
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.accent),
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
