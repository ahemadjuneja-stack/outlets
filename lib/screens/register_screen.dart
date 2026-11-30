import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../app_theme.dart';
import '../state/auth_provider.dart';
import '../widgets/common.dart';

/// New vendor registration: name, city, phone, email + password.
///
/// After signup the vendor is NOT let into the app straight away -
/// Firebase sends a verification email and the root Verify Email gate
/// stays up until the link in it is tapped. A fake email never gets
/// that link, so it can never enter the app.
class RegisterScreen extends StatefulWidget {
  const RegisterScreen({super.key});

  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  final _name = TextEditingController();
  final _city = TextEditingController();
  final _phone = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _obscure = true;

  @override
  void dispose() {
    _name.dispose();
    _city.dispose();
    _phone.dispose();
    _email.dispose();
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  bool _validate() {
    final name = _name.text.trim();
    final city = _city.text.trim();
    final phone = _phone.text.trim();
    final email = _email.text.trim();
    final pass = _password.text;

    if (name.isEmpty || name.length < 2) {
      _toast('Please enter your name');
      return false;
    }
    if (city.isEmpty || city.length < 2) {
      _toast('Please enter your city');
      return false;
    }
    // Indian mobile numbers: 10 digits (optionally prefixed with +91 / 0).
    var norm = phone.replaceAll(RegExp(r'[^0-9]'), '');
    if (norm.length == 12 && norm.startsWith('91')) norm = norm.substring(2);
    if (norm.length == 11 && norm.startsWith('0')) norm = norm.substring(1);
    if (!RegExp(r'^[1-9][0-9]{9}$').hasMatch(norm)) {
      _toast('Please enter a valid 10-digit phone number');
      return false;
    }
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
      _toast('Please enter a valid email address');
      return false;
    }
    if (pass.length < 6) {
      _toast('Password must be at least 6 characters');
      return false;
    }
    if (pass != _confirm.text) {
      _toast('Passwords do not match');
      return false;
    }
    return true;
  }

  Future<void> _submit() async {
    if (!_validate()) return;
    final auth = context.read<AuthProvider>();
    final profile = VendorProfile(
      name: _name.text.trim(),
      city: _city.text.trim(),
      phone: _phone.text.trim(),
    );
    final err = await auth.register(profile, _email.text.trim(), _password.text);
    if (!mounted) return;
    if (err != null) {
      _toast(err);
      return;
    }
    // Registration succeeded: the root gate now shows the Verify Email
    // screen (email verification link sent to this address).
    _toast('Verification email sent - please check your inbox');
  }

  Future<void> _google() async {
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
                const SizedBox(height: 10),
                const BrandMark(height: 40),
                const SizedBox(height: 18),
                const Text(
                  'Create your account',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 8),
                Text(
                  'Your email will be verified before you can use the app.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 14.5, color: AppColors.textDim, height: 1.4),
                ),
                const SizedBox(height: 24),
                TextField(
                  controller: _name,
                  textCapitalization: TextCapitalization.words,
                  inputFormatters: [LengthLimitingTextInputFormatter(80)],
                  style: const TextStyle(fontSize: 17),
                  decoration: const InputDecoration(
                    labelText: 'Your Name',
                    prefixIcon: Icon(Icons.person_outline),
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _city,
                  textCapitalization: TextCapitalization.words,
                  inputFormatters: [LengthLimitingTextInputFormatter(60)],
                  style: const TextStyle(fontSize: 17),
                  decoration: const InputDecoration(
                    labelText: 'City',
                    prefixIcon: Icon(Icons.location_city_outlined),
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _phone,
                  keyboardType: TextInputType.phone,
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'[0-9+\s]')),
                    LengthLimitingTextInputFormatter(15),
                  ],
                  style: const TextStyle(fontSize: 17),
                  decoration: const InputDecoration(
                    labelText: 'Phone Number',
                    hintText: '10-digit mobile number',
                    prefixIcon: Icon(Icons.phone_outlined),
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _email,
                  keyboardType: TextInputType.emailAddress,
                  style: const TextStyle(fontSize: 17),
                  decoration: const InputDecoration(
                    labelText: 'Email',
                    prefixIcon: Icon(Icons.mail_outline),
                  ),
                ),
                const SizedBox(height: 14),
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
                const SizedBox(height: 14),
                TextField(
                  controller: _confirm,
                  obscureText: _obscure,
                  style: const TextStyle(fontSize: 17),
                  decoration: const InputDecoration(
                    labelText: 'Confirm Password',
                    prefixIcon: Icon(Icons.lock_outline),
                  ),
                ),
                const SizedBox(height: 24),
                FilledButton(
                  onPressed: auth.busy ? null : _submit,
                  child: auth.busy
                      ? const SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(
                              color: AppColors.onAccent, strokeWidth: 3),
                        )
                      : const Text('Create Account'),
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    const Expanded(child: Divider(color: AppColors.surface2)),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      child: Text(
                        'OR',
                        style: TextStyle(fontSize: 13, color: AppColors.textDim),
                      ),
                    ),
                    const Expanded(child: Divider(color: AppColors.surface2)),
                  ],
                ),
                const SizedBox(height: 18),
                OutlinedButton.icon(
                  onPressed: auth.busy ? null : _google,
                  icon: const Text('G', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
                  label: const Text('Continue with Google',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                ),
                const SizedBox(height: 16),
                TextButton(
                  onPressed: auth.busy
                      ? null
                      : () => Navigator.of(context).pop(),
                  child: const Text(
                    'Already have an account? Sign In',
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
