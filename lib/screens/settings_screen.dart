import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_theme.dart';
import '../data/pin_service.dart';
import '../data/remote_config_service.dart';
import '../state/auth_provider.dart';
import '../state/settings_provider.dart';
import '../widgets/pin_gate.dart';
import 'admin_screen.dart';
import 'privacy_policy_screen.dart';
import 'share_links_screen.dart';

/// Settings screen, reachable from the small gear button on both the
/// Catalog and the Godown screens. Only what is really needed:
/// - Show Price (OFF by default)
/// - Show Godown (ON by default - turn OFF while a customer is holding the
///   phone so they cannot tamper with the catalog; turning it back ON
///   shows the Godown display again immediately).
/// - Show Orders (ON by default - turn OFF to hide the Orders tab on
///   phones that should not see incoming orders, e.g. a counter phone).
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();
    final rc = context.watch<RemoteConfigService>();
    final auth = context.watch<AuthProvider>();
    final isAdmin = AdminScreen.isAdminFor(rc, auth.email);

    return PinGate(
      title: 'Settings',
      child: Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (isAdmin) ...[
            // Admin Console - only for admin emails (Remote Config key
            // admin_emails). Manage vendors, subscriptions and phones.
            Container(
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppColors.accent, width: 1.2),
              ),
              child: ListTile(
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
                leading: const Icon(Icons.admin_panel_settings_outlined,
                    size: 30, color: AppColors.accent),
                title: const Text('Admin Console',
                    style:
                        TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                subtitle: const Padding(
                  padding: EdgeInsets.only(top: 6, right: 8),
                  child: Text(
                    'Manage vendors, subscriptions and phones.',
                    style:
                        TextStyle(fontSize: 13.5, color: AppColors.textDim),
                  ),
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const AdminScreen()),
                ),
              ),
            ),
            const SizedBox(height: 14),
          ],
          Container(
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.border, width: 1.2),
            ),
            child: SwitchListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
              value: settings.showPrice,
              onChanged: (v) => settings.setShowPrice(v),
              title: const Text('Show Price', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              subtitle: Padding(
                padding: const EdgeInsets.only(top: 6, right: 8),
                child: Text(
                  settings.showPrice
                      ? 'ON - price box appears while adding products and prices show in the cart & orders.'
                      : 'OFF - prices stay hidden. Customers read the price from the product photo. Turn ON to enter prices.',
                  style: const TextStyle(fontSize: 13.5, color: AppColors.textDim, height: 1.4),
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Container(
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.border, width: 1.2),
            ),
            child: SwitchListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
              value: settings.showGodown,
              onChanged: (v) => settings.setShowGodown(v),
              title: const Text('Show Godown', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              subtitle: Padding(
                padding: const EdgeInsets.only(top: 6, right: 8),
                child: Text(
                  settings.showGodown
                      ? 'ON - the Godown tab stays visible for shop staff.'
                      : 'OFF - the Godown tab is hidden. Customers holding the phone cannot tamper with the catalog. Flip it back ON anytime - it shows again immediately.',
                  style: const TextStyle(fontSize: 13.5, color: AppColors.textDim, height: 1.4),
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Container(
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.border, width: 1.2),
            ),
            child: SwitchListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
              value: settings.showOrders,
              onChanged: (v) => settings.setShowOrders(v),
              title: const Text('Show Orders', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              subtitle: Padding(
                padding: const EdgeInsets.only(top: 6, right: 8),
                child: Text(
                  settings.showOrders
                      ? 'ON - the Orders tab stays visible on this phone.'
                      : 'OFF - the Orders tab is hidden on this phone. Orders keep arriving on other devices.',
                  style: const TextStyle(fontSize: 13.5, color: AppColors.textDim, height: 1.4),
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),
          // Share catalog link: a 24-hour customer web link (catalog +
          // cart + checkout, no login). Orders arrive in Incoming.
          Container(
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.accent, width: 1.2),
            ),
            child: ListTile(
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
              leading: const Icon(Icons.share_outlined,
                  size: 28, color: AppColors.accent),
              title: const Text('Share catalog link',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              subtitle: const Padding(
                padding: EdgeInsets.only(top: 6, right: 8),
                child: Text(
                  'Send customers a link - they browse your catalog and place orders without any login. Orders arrive in Incoming.',
                  style: TextStyle(
                      fontSize: 13.5, color: AppColors.textDim, height: 1.4),
                ),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) =>
                      ShareLinksScreen(uid: auth.uid),
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),
          AnimatedBuilder(
            animation: PinService.I,
            builder: (context, _) {
              final hasPin = PinService.I.hasPin;
              return Container(
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: AppColors.border, width: 1.2),
                ),
                child: ListTile(
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
                  leading: Icon(
                    hasPin ? Icons.lock_outline : Icons.lock_open_outlined,
                    size: 28,
                    color: AppColors.accent,
                  ),
                  title: Text(
                    hasPin ? 'Change or remove PIN' : 'Set a PIN',
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                  ),
                  subtitle: const Padding(
                    padding: EdgeInsets.only(top: 6, right: 8),
                    child: Text(
                      'Settings, Godown and Orders unlock with this 4-digit PIN. The PIN is stored only on this phone, in hashed form.',
                      style: TextStyle(fontSize: 13.5, color: AppColors.textDim, height: 1.4),
                    ),
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () async {
                    final changed = await showChangePinDialog(context);
                    if (changed && context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('PIN updated')),
                      );
                    }
                  },
                ),
              );
            },
          ),
          const SizedBox(height: 14),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 8),
            child: Text(
              'Everything else (variants, photos, orders) works the same on every device. '
              'These settings apply to this phone only.',
              style: TextStyle(fontSize: 13.5, color: AppColors.textDim, height: 1.5),
            ),
          ),
          const SizedBox(height: 26),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 8),
            child: Text('Account & data',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          ),
          const SizedBox(height: 10),
          Container(
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.border, width: 1.2),
            ),
            child: ListTile(
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
              leading: const Icon(Icons.privacy_tip_outlined,
                  size: 28, color: AppColors.accent),
              title: const Text('Privacy Policy',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              subtitle: const Padding(
                padding: EdgeInsets.only(top: 6, right: 8),
                child: Text(
                  'What data is stored, why, and how to delete it.',
                  style: TextStyle(fontSize: 13.5, color: AppColors.textDim, height: 1.4),
                ),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const PrivacyPolicyScreen()),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Container(
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.danger, width: 1.2),
            ),
            child: ListTile(
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
              leading: const Icon(Icons.delete_forever_outlined,
                  size: 28, color: AppColors.danger),
              title: const Text('Delete account',
                  style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: AppColors.danger)),
              subtitle: const Padding(
                padding: EdgeInsets.only(top: 6, right: 8),
                child: Text(
                  'Permanently deletes your account, catalog, orders, photos and login.',
                  style: TextStyle(fontSize: 13.5, color: AppColors.textDim, height: 1.4),
                ),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                final done = await showDialog<bool>(
                  context: context,
                  barrierDismissible: false,
                  builder: (_) => const _DeleteAccountDialog(),
                );
                if (done == true && context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Account deleted')),
                  );
                }
              },
            ),
          ),
        ],
      ),
    ));
  }
}

/// Two-step confirmation for account deletion. Typing DELETE prevents an
/// accidental tap from destroying a vendor's whole catalog and history.
class _DeleteAccountDialog extends StatefulWidget {
  const _DeleteAccountDialog();

  @override
  State<_DeleteAccountDialog> createState() => _DeleteAccountDialogState();
}

class _DeleteAccountDialogState extends State<_DeleteAccountDialog> {
  final _confirm = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _delete() async {
    if (_confirm.text.trim().toUpperCase() != 'DELETE') {
      setState(() => _error = 'Type DELETE to confirm');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final err = await context.read<AuthProvider>().deleteAccount();
    if (!mounted) return;
    if (err == null) {
      Navigator.pop(context, true);
    } else {
      setState(() {
        _busy = false;
        _error = err;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Delete account?'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'This action is permanent:\n'
              '• Your catalog, orders and photos will be deleted\n'
              '• Your cloud data will be deleted\n'
              '• Your login account will be deleted\n\n'
              'This cannot be undone. Type DELETE to confirm.',
              style: TextStyle(fontSize: 14.5, height: 1.5),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _confirm,
              enabled: !_busy,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(
                labelText: 'Type DELETE',
                prefixIcon: Icon(Icons.delete_forever_outlined),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(_error!,
                  style: const TextStyle(color: AppColors.danger, fontSize: 13.5)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context, false),
          child: const Text('No'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.danger,
            foregroundColor: Colors.black,
          ),
          onPressed: _busy ? null : _delete,
          child: _busy
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Delete'),
        ),
      ],
    );
  }
}
