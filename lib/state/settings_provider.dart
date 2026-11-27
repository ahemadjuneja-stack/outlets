import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// App-level settings, stored locally on this device.
///
/// [showPrice] is OFF by default: vendors usually keep the price inside the
/// product photo itself, so price fields stay completely hidden (product
/// upload, product view, cart, orders) until the vendor turns it ON here.
///
/// [showGodown] is ON by default. Turning it OFF hides the Godown tab and
/// entry points so a customer holding the phone cannot tamper with the
/// catalog; turning it back ON shows the Godown display immediately.
///
/// [showOrders] is ON by default. Turning it OFF hides the Orders tab
/// (e.g. when only the boss should see incoming orders on this phone).
class SettingsProvider extends ChangeNotifier {
  SettingsProvider._();

  static final SettingsProvider I = SettingsProvider._();

  static const String _kShowPrice = 'setting_show_price';
  static const String _kShowGodown = 'setting_show_godown';
  static const String _kShowOrders = 'setting_show_orders';

  bool _showPrice = false;
  bool _showGodown = true;
  bool _showOrders = true;

  /// OFF by default - customers read the price directly from the image.
  bool get showPrice => _showPrice;

  /// ON by default - hide it while a customer is browsing the catalog.
  bool get showGodown => _showGodown;

  /// ON by default - hide the Orders tab on phones that should not see it.
  bool get showOrders => _showOrders;

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _showPrice = prefs.getBool(_kShowPrice) ?? false;
      _showGodown = prefs.getBool(_kShowGodown) ?? true;
      _showOrders = prefs.getBool(_kShowOrders) ?? true;
    } catch (_) {}
    notifyListeners();
  }

  Future<void> setShowPrice(bool value) async {
    _showPrice = value;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_kShowPrice, value);
    } catch (_) {}
  }

  Future<void> setShowGodown(bool value) async {
    _showGodown = value;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_kShowGodown, value);
    } catch (_) {}
  }

  Future<void> setShowOrders(bool value) async {
    _showOrders = value;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_kShowOrders, value);
    } catch (_) {}
  }
}
