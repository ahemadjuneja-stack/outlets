import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_theme.dart';
import '../state/settings_provider.dart';

/// Settings screen. Only what is really needed - starts with the
/// optional Price toggle (OFF by default).
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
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
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 8),
            child: Text(
              'Everything else (variants, photos, orders) works the same on every device. '
              'This setting applies to this phone only.',
              style: TextStyle(fontSize: 13.5, color: AppColors.textDim, height: 1.5),
            ),
          ),
        ],
      ),
    );
  }
}
