import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../app_theme.dart';
import '../state/auth_provider.dart';
import '../widgets/common.dart';

/// Which form this screen shows.
enum RegisterMode {
  /// Classic registration (from "New vendor? Create Account"):
  /// outlet name, owner, city, phone, email + password. Afterwards the
  /// root Verify Email gate stays up until the vendor taps the link
  /// in the verification email.
  email,

  /// First-time Google sign-in: the Google account is already created
  /// and verified, but has no business profile yet. Collect the outlet
  /// details, save them, then the vendor goes straight into the app.
  googleSetup,
}

/// New User Registration / business-profile setup.
///
/// - email mode: name, city, phone, email + password. After signup the
///   vendor is NOT let into the app straight away - Firebase sends a
///   verification email and the root Verify Email gate stays up until
///   the link in it is tapped. A fake email never gets that link, so it
///   can never enter the app.
/// - googleSetup mode: shown automatically after a first-time Google
///   sign-in (registered vendors skip it and go straight to the app).
///   Collects only the missing business details; email + owner name are
///   prefilled from the Google account.
class RegisterScreen extends StatefulWidget {
  final RegisterMode mode;
  const RegisterScreen({super.key, this.mode = RegisterMode.email});

  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  final _business = TextEditingController();
  final _owner = TextEditingController();
  final _city = TextEditingController();
  final _phone = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _obscure = true;

  /// Inline per-field validation messages (rendered under each field).
  Map<String, String?> _errors = const {};

  bool get _isGoogleSetup => widget.mode == RegisterMode.googleSetup;

  @override
  void initState() {
    super.initState();
    if (_isGoogleSetup) {
      // Prefill from the signed-in Google account.
      final auth = context.read<AuthProvider>();
      final u = auth.user;
      _owner.text = u?.displayName ?? '';
      _email.text = u?.email ?? '';
    }
  }

  @override
  void dispose() {
    _business.dispose();
    _owner.dispose();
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

  void _setErrors(Map<String, String?> errors) =>
      setState(() => _errors = errors);

  /// Normalizes an Indian mobile number to 10 digits (strips +91 / 0
  /// prefixes and separators). Returns null when invalid.
  String? _normalizePhone(String raw) {
    var norm = raw.replaceAll(RegExp(r'[^0-9]'), '');
    if (norm.length == 12 && norm.startsWith('91')) norm = norm.substring(2);
    if (norm.length == 11 && norm.startsWith('0')) norm = norm.substring(1);
    return RegExp(r'^[1-9][0-9]{9}$').hasMatch(norm) ? norm : null;
  }

  /// Validates every field, showing inline messages. Returns the
  /// normalized profile + (email mode) email/password, or null.
  _ValidatedForm? _validate() {
    final business = _business.text.trim();
    final owner = _owner.text.trim();
    final city = _city.text.trim();
    final phone = _normalizePhone(_phone.text.trim());
    final email = _email.text.trim();

    final errors = <String, String?>{};
    if (business.length < 2) {
      errors['business'] = 'Enter your outlet / business name';
    }
    if (owner.length < 2) {
      errors['owner'] = 'Enter the owner / contact name';
    }
    if (city.length < 2) {
      errors['city'] = 'Enter your city';
    }
    if (phone == null) {
      errors['phone'] = 'Enter a valid 10-digit phone number';
    }
    if (!_isGoogleSetup) {
      if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
        errors['email'] = 'Enter a valid email address';
      }
      if (_password.text.length < 6) {
        errors['password'] = 'At least 6 characters';
      }
      if (_password.text != _confirm.text) {
        errors['confirm'] = 'Passwords do not match';
      }
    }
    _setErrors(errors);
    if (errors.isNotEmpty) return null;
    return _ValidatedForm(
      profile: VendorProfile(
        name: business,
        ownerName: owner,
        city: city,
        phone: phone!,
      ),
      email: email,
    );
  }

  Future<void> _submit() async {
    final form = _validate();
    if (form == null) return;
    final auth = context.read<AuthProvider>();

    if (_isGoogleSetup) {
      // Finish the Google first-time flow: save the profile and the
      // root gate routes the vendor straight into the app.
      final err = await auth.completeGoogleRegistration(form.profile);
      if (!mounted) return;
      if (err != null) {
        _toast(err);
        return;
      }
      _toast('Welcome! Your outlet is ready.');
      return;
    }

    final err = await auth.register(form.profile, form.email, _password.text);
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
    final busy = auth.busy;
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
                Text(
                  _isGoogleSetup ? 'Set up your outlet' : 'Create your account',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 8),
                Text(
                  _isGoogleSetup
                      ? 'Almost done! Just tell us about your business to finish setting up your account.'
                      : 'Your email will be verified before you can use the app.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 14.5, color: AppColors.textDim, height: 1.4),
                ),
                const SizedBox(height: 24),
                if (_isGoogleSetup) ...[
                  // Signed-in Google account chip (read-only).
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppColors.surface2),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.check_circle, color: AppColors.accent, size: 20),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _email.text.isEmpty ? 'Google account' : _email.text,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),
                ],
                TextField(
                  controller: _business,
                  enabled: !busy,
                  textCapitalization: TextCapitalization.words,
                  inputFormatters: [LengthLimitingTextInputFormatter(80)],
                  style: const TextStyle(fontSize: 17),
                  decoration: InputDecoration(
                    labelText: 'Outlet / Business Name',
                    prefixIcon: const Icon(Icons.storefront_outlined),
                    errorText: _errors['business'],
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _owner,
                  enabled: !busy,
                  textCapitalization: TextCapitalization.words,
                  inputFormatters: [LengthLimitingTextInputFormatter(60)],
                  style: const TextStyle(fontSize: 17),
                  decoration: InputDecoration(
                    labelText: 'Owner / Contact Name',
                    prefixIcon: const Icon(Icons.person_outline),
                    errorText: _errors['owner'],
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _city,
                  enabled: !busy,
                  textCapitalization: TextCapitalization.words,
                  inputFormatters: [LengthLimitingTextInputFormatter(60)],
                  style: const TextStyle(fontSize: 17),
                  decoration: InputDecoration(
                    labelText: 'City',
                    prefixIcon: const Icon(Icons.location_city_outlined),
                    errorText: _errors['city'],
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _phone,
                  enabled: !busy,
                  keyboardType: TextInputType.phone,
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'[0-9+\s]')),
                    LengthLimitingTextInputFormatter(15),
                  ],
                  style: const TextStyle(fontSize: 17),
                  decoration: InputDecoration(
                    labelText: 'Phone / WhatsApp Number',
                    hintText: '10-digit mobile number',
                    prefixIcon: const Icon(Icons.phone_outlined),
                    errorText: _errors['phone'],
                  ),
                ),
                const SizedBox(height: 14),
                if (!_isGoogleSetup) ...[
                  TextField(
                    controller: _email,
                    enabled: !busy,
                    keyboardType: TextInputType.emailAddress,
                    style: const TextStyle(fontSize: 17),
                    decoration: InputDecoration(
                      labelText: 'Email',
                      prefixIcon: const Icon(Icons.mail_outline),
                      errorText: _errors['email'],
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _password,
                    enabled: !busy,
                    obscureText: _obscure,
                    style: const TextStyle(fontSize: 17),
                    decoration: InputDecoration(
                      labelText: 'Password',
                      prefixIcon: const Icon(Icons.lock_outline),
                      errorText: _errors['password'],
                      suffixIcon: IconButton(
                        icon: Icon(_obscure ? Icons.visibility_off_outlined : Icons.visibility_outlined),
                        onPressed: () => setState(() => _obscure = !_obscure),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _confirm,
                    enabled: !busy,
                    obscureText: _obscure,
                    style: const TextStyle(fontSize: 17),
                    decoration: InputDecoration(
                      labelText: 'Confirm Password',
                      prefixIcon: const Icon(Icons.lock_outline),
                      errorText: _errors['confirm'],
                    ),
                  ),
                ],
                const SizedBox(height: 24),
                // Submit is disabled while busy - no duplicate
                // registrations from double taps.
                FilledButton(
                  onPressed: busy ? null : _submit,
                  child: busy
                      ? const SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(
                              color: AppColors.onAccent, strokeWidth: 3),
                        )
                      : Text(_isGoogleSetup ? 'Save & Continue' : 'Create Account'),
                ),
                const SizedBox(height: 18),
                if (!_isGoogleSetup) ...[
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
                    onPressed: busy ? null : _google,
                    icon: busy
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text('G',
                            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
                    label: const Text('Continue with Google',
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                  ),
                  const SizedBox(height: 16),
                  TextButton(
                    onPressed: busy ? null : () => Navigator.of(context).pop(),
                    child: const Text(
                      'Already have an account? Sign In',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.accent),
                    ),
                  ),
                ] else ...[
                  // Wrong Google account? Leave cleanly - back to the
                  // welcome screen, no half-finished profile saved.
                  TextButton.icon(
                    onPressed: busy
                        ? null
                        : () => context.read<AuthProvider>().signOut(),
                    icon: const Icon(Icons.logout, size: 19),
                    label: const Text(
                      'Use a different account',
                      style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Validated form values returned by [_RegisterScreenState._validate].
class _ValidatedForm {
  final VendorProfile profile;
  final String email;
  const _ValidatedForm({required this.profile, required this.email});
}
