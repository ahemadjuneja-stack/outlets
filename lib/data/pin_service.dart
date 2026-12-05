import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Local 4-digit PIN protecting Settings, Godown and Orders.
///
/// The PIN itself is NEVER stored. We keep:
///   version $ iterations $ salt(base64) $ hash(base64)
/// where hash = iterated SHA-256 over (salt + pin). A random 16-byte salt
/// makes rainbow tables useless; the iteration count makes brute-forcing
/// all 10,000 PINs slower (it is still only a 4-digit PIN, so this is a
/// convenience lock, not a replacement for the Google account).
class PinService extends ChangeNotifier {
  PinService._();
  static final PinService I = PinService._();

  static const String _key = 'app_pin_v1';
  static const int _iterations = 60000;
  static const int _version = 1;

  bool _hasPin = false;
  bool get hasPin => _hasPin;

  /// Unlocked for this app run only (relocks on a fresh launch).
  bool _unlocked = false;
  bool get isUnlocked => _unlocked;

  /// Loaded once at startup so gates can decide synchronously.
  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _hasPin = (prefs.getString(_key) ?? '').isNotEmpty;
    } catch (_) {
      _hasPin = false;
    }
  }

  bool isValidPin(String pin) => RegExp(r'^\d{4}$').hasMatch(pin);

  Future<bool> setPin(String pin) async {
    if (!isValidPin(pin)) return false;
    try {
      final salt = _randomBytes(16);
      final hash = _derive(pin, salt, _iterations);
      final value =
          '$_version\$$_iterations\$${base64Encode(salt)}\$${base64Encode(hash)}';
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, value);
      _hasPin = true;
      _unlocked = true;
      notifyListeners();
      return true;
    } catch (e, s) {
      debugPrint('PIN save failed: $e $s');
      return false;
    }
  }

  Future<bool> verify(String pin) async {
    if (!isValidPin(pin)) return false;
    try {
      final prefs = await SharedPreferences.getInstance();
      final stored = prefs.getString(_key) ?? '';
      final parts = stored.split(r'$');
      if (parts.length != 4) return false;
      final iterations = int.tryParse(parts[1]) ?? 0;
      if (iterations <= 0) return false;
      final salt = base64Decode(parts[2]);
      final expected = base64Decode(parts[3]);
      final actual = _derive(pin, salt, iterations);
      if (actual.length != expected.length) return false;
      // Constant-time-ish comparison.
      var diff = 0;
      for (var i = 0; i < actual.length; i++) {
        diff |= actual[i] ^ expected[i];
      }
      if (diff == 0) {
        _unlocked = true;
        notifyListeners();
      }
      return diff == 0;
    } catch (_) {
      return false;
    }
  }

  Future<void> clearPin() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_key);
    } catch (_) {}
    _hasPin = false;
    _unlocked = false;
    notifyListeners();
  }

  void markUnlocked() {
    _unlocked = true;
    notifyListeners();
  }

  void lock() {
    _unlocked = false;
    notifyListeners();
  }

  static List<int> _randomBytes(int length) {
    final r = Random.secure();
    return List<int>.generate(length, (_) => r.nextInt(256));
  }

  /// Iterated SHA-256: H(salt || H(salt || H(... H(salt || pin)))).
  static List<int> _derive(String pin, List<int> salt, int iterations) {
    var digest = sha256.convert(<int>[...salt, ...utf8.encode(pin)]).bytes;
    for (var i = 1; i < iterations; i++) {
      digest = sha256.convert(<int>[...salt, ...digest]).bytes;
    }
    return digest;
  }
}
