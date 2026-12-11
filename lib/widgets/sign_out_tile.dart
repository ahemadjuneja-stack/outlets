import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_theme.dart';
import '../state/auth_provider.dart';

/// Account control for Settings: shows the signed-in Google email and
/// signs out after a confirmation. Signing out deletes NOTHING - the
/// cloud copy stays intact, and the Login screen appears immediately so
/// the vendor can sign back in (or switch account) on this phone.
class SignOutTile extends StatefulWidget {
  const SignOutTile({super.key});

  @override
  State<SignOutTile> createState() => _SignOutTileState();
}

class _SignOutTileState extends State<SignOutTile> {
  bool _busy = false;

  Future<void> _confirmAndSignOut() async {
    if (_busy) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Sign out?'),
        content: const Text(
          'Your catalog, orders and photos stay safe in your account. '
          'You can sign in again with Google anytime on this phone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const ValueKey('confirm-sign-out'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Sign out'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    final auth = context.read<AuthProvider>();
    try {
      await auth.signOut();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (!mounted) return;
    // Settings was pushed on top of HomeShell; the root now renders the
    // LoginScreen underneath. Drop the pushed route so it is visible.
    Navigator.of(context).popUntil((r) => r.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    final email = context.watch<AuthProvider>().email;
    final signedIn = email != null && email.trim().isNotEmpty;
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border, width: 1.2),
      ),
      child: ListTile(
        key: const ValueKey('sign-out-tile'),
        contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
        leading: _busy
            ? const SizedBox(
                width: 28,
                height: 28,
                child: CircularProgressIndicator(strokeWidth: 2.5),
              )
            : const Icon(Icons.logout, size: 28, color: AppColors.accent),
        title: const Text('Sign out',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 6, right: 8),
          child: Text(
            signedIn
                ? 'Signed in as $email. Sign out to use another Google account '
                    'on this phone - your data stays safe.'
                : 'Sign out of this phone. Your catalog and orders stay safe '
                    'in your account.',
            style: const TextStyle(
                fontSize: 13.5, color: AppColors.textDim, height: 1.4),
          ),
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: _busy ? null : _confirmAndSignOut,
      ),
    );
  }
}
