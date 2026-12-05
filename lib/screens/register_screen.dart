import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../app_theme.dart';
import '../state/auth_provider.dart';
import '../widgets/common.dart';

/// Outlet details collected after the FIRST Google sign-in:
/// outlet name, city and phone. The vendor can tap "Skip" and go straight
/// into the app - the details can be filled later.
///
/// Email/password registration has been removed: login is Google only.
class RegisterScreen extends StatefulWidget {
  const RegisterScreen({super.key});

  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  final _business = TextEditingController();
  final _city = TextEditingController();
  final _phone = TextEditingController();

  /// Inline per-field validation messages (rendered under each field).
  Map<String, String?> _errors = const {};
  bool _skipping = false;

  @override
  void initState() {
    super.initState();
    // Prefill the outlet name from the Google display name as a handy
    // starting point; the vendor can edit it.
    final auth = context.read<AuthProvider>();
    _business.text = auth.user?.displayName ?? '';
  }

  @override
  void dispose() {
    _business.dispose();
    _city.dispose();
    _phone.dispose();
    super.dispose();
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  /// Normalizes an Indian mobile number to 10 digits (strips +91 / 0
  /// prefixes and separators). Returns null when invalid.
  String? _normalizePhone(String raw) {
    var norm = raw.replaceAll(RegExp(r'[^0-9]'), '');
    if (norm.length == 12 && norm.startsWith('91')) norm = norm.substring(2);
    if (norm.length == 11 && norm.startsWith('0')) norm = norm.substring(1);
    return RegExp(r'^[1-9][0-9]{9}$').hasMatch(norm) ? norm : null;
  }

  VendorProfile? _validate() {
    final business = _business.text.trim();
    final city = _city.text.trim();
    final phone = _normalizePhone(_phone.text.trim());

    final errors = <String, String?>{};
    if (business.length < 2) {
      errors['business'] = 'Outlet ka naam likho';
    }
    if (city.length < 2) {
      errors['city'] = 'City ka naam likho';
    }
    if (phone == null) {
      errors['phone'] = '10 digit ka sahi mobile number likho';
    }
    setState(() => _errors = errors);
    if (errors.isNotEmpty) return null;
    return VendorProfile(name: business, city: city, phone: phone!);
  }

  Future<void> _submit() async {
    final profile = _validate();
    if (profile == null) return;
    final err = await context.read<AuthProvider>().completeGoogleRegistration(profile);
    if (!mounted) return;
    if (err != null) {
      _toast(err);
      return;
    }
    _toast('Dhanyavaad! Outlet ready hai.');
  }

  Future<void> _skip() async {
    setState(() => _skipping = true);
    await context.read<AuthProvider>().skipProfileSetup();
    if (!mounted) return;
    setState(() => _skipping = false);
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final busy = auth.busy || _skipping;
    final email = auth.user?.email ?? '';

    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: 10),
                const BrandMark(height: 40),
                const SizedBox(height: 20),
                const Text(
                  'Outlet ki detail bharo',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Bas 3 choti details - baad me bhi bhar sakte ho.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 15, color: AppColors.textDim, height: 1.4),
                ),
                const SizedBox(height: 22),
                if (email.isNotEmpty) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppColors.surface2),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.check_circle, color: AppColors.accent, size: 22),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            email,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600),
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
                    labelText: 'Outlet / Dukan ka naam',
                    prefixIcon: const Icon(Icons.storefront_outlined),
                    errorText: _errors['business'],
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
                    labelText: 'City / Shahar',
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
                    labelText: 'Mobile / WhatsApp number',
                    hintText: '10 digit mobile number',
                    prefixIcon: const Icon(Icons.phone_outlined),
                    errorText: _errors['phone'],
                  ),
                ),
                const SizedBox(height: 26),
                FilledButton(
                  onPressed: busy ? null : _submit,
                  child: busy
                      ? const SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(
                              color: AppColors.onAccent, strokeWidth: 3),
                        )
                      : const Text('Save karo'),
                ),
                const SizedBox(height: 10),
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.text,
                    side: const BorderSide(color: AppColors.border, width: 1.4),
                    minimumSize: const Size.fromHeight(52),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                  onPressed: busy ? null : _skip,
                  child: const Text('Skip karo - baad me bharunga'),
                ),
                const SizedBox(height: 16),
                TextButton.icon(
                  onPressed: busy ? null : () => context.read<AuthProvider>().signOut(),
                  icon: const Icon(Icons.logout, size: 19),
                  label: const Text(
                    'Doosra Google account use karo',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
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
