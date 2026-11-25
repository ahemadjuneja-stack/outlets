import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// App-level settings, stored locally on this device.
///
/// [showPrice] is OFF by default: vendors usually keep the price inside the
/// product photo itself, so price fields stay completely hidden (product
/// upload, product view, cart, orders) until the vendor turns it ON here.
class SettingsProvider extends ChangeNotifier {
  SettingsProvider._();

  static final SettingsProvider I = SettingsProvider._();

  static const String _kShowPrice = 'setting_show_price';

  bool _showPrice = false;

  /// OFF by default - customers read the price directly from the image.
  bool get showPrice => _showPrice;

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _showPrice = prefs.getBool(_kShowPrice) ?? false;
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
}
