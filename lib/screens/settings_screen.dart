import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_theme.dart';
import '../data/remote_config_service.dart';
import '../state/auth_provider.dart';
import '../state/settings_provider.dart';
import 'admin_screen.dart';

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

    return Scaffold(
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
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 8),
            child: Text(
              'Everything else (variants, photos, orders) works the same on every device. '
              'These settings apply to this phone only.',
              style: TextStyle(fontSize: 13.5, color: AppColors.textDim, height: 1.5),
            ),
          ),
        ],
      ),
    );
  }
}
