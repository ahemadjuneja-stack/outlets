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

  // ---- Wrong-PIN lockout --------------------------------------------
  /// How many wrong PINs are allowed before the wait kicks in.
  static const int maxWrongAttempts = 5;

  /// The FIRST lockout wait. Every further lockout doubles it.
  static const Duration baseLockout = Duration(seconds: 30);

  /// Ceiling for the doubling so a long-forgotten PIN cannot lock a
  /// vendor out for hours.
  static const Duration maxLockout = Duration(minutes: 15);

  /// Persisted so a lockout survives an app restart (killing the app
  /// must not reset the counter - that would defeat the whole lockout).
  static const String _attemptsKey = 'pin_failed_attempts';
  static const String _lockoutUntilKey = 'pin_lockout_until';
  static const String _lockoutCountKey = 'pin_lockout_count';

  /// Injectable clock so the lockout growth is testable without real
  /// waiting. Production code must always read the time through this.
  @visibleForTesting
  static DateTime Function() clock = DateTime.now;

  int _failedAttempts = 0;
  DateTime? _lockoutUntil;
  int _lockoutCount = 0;

  bool _hasPin = false;
  bool get hasPin => _hasPin;

  /// Unlocked for this app run only (relocks on a fresh launch).
  bool _unlocked = false;
  bool get isUnlocked => _unlocked;

  /// True while the wrong-PIN lockout is still running.
  bool get isLockedOut => lockoutRemaining != null;

  /// How much longer this lockout still runs (null = not locked out).
  Duration? get lockoutRemaining {
    final until = _lockoutUntil;
    if (until == null) return null;
    final remaining = until.difference(clock());
    return remaining.isNegative ? null : remaining;
  }

  /// Loaded once at startup so gates can decide synchronously.
  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _hasPin = (prefs.getString(_key) ?? '').isNotEmpty;
      _failedAttempts = prefs.getInt(_attemptsKey) ?? 0;
      _lockoutCount = prefs.getInt(_lockoutCountKey) ?? 0;
      final until = prefs.getInt(_lockoutUntilKey) ?? 0;
      _lockoutUntil =
          until > 0 ? DateTime.fromMillisecondsSinceEpoch(until) : null;
    } catch (_) {
      _hasPin = false;
      _failedAttempts = 0;
      _lockoutCount = 0;
      _lockoutUntil = null;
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
    // Locked out? Even the CORRECT PIN is refused until the wait is
    // over - otherwise the lockout would be a free brute-force oracle.
    if (isLockedOut) return false;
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
        await _resetLockout(prefs);
        _unlocked = true;
        notifyListeners();
      } else {
        await _registerWrongAttempt(prefs);
      }
      return diff == 0;
    } catch (_) {
      return false;
    }
  }

  /// One wrong PIN: after [maxWrongAttempts] in a row, a lockout starts
  /// and every further lockout waits twice as long (30s, 60s, 120s ...,
  /// capped at [maxLockout]). The state is persisted so restarting the
  /// app neither escapes the wait nor resets the growth.
  Future<void> _registerWrongAttempt(SharedPreferences prefs) async {
    _failedAttempts++;
    if (_failedAttempts >= maxWrongAttempts) {
      _lockoutCount++;
      var wait = baseLockout;
      for (var i = 1; i < _lockoutCount; i++) {
        wait *= 2;
        if (wait >= maxLockout) {
          wait = maxLockout;
          break;
        }
      }
      _lockoutUntil = clock().add(wait);
      _failedAttempts = 0; // the next lockout needs 5 fresh wrongs
    }
    try {
      await prefs.setInt(_attemptsKey, _failedAttempts);
      await prefs.setInt(_lockoutUntilKey,
          _lockoutUntil?.millisecondsSinceEpoch ?? 0);
      await prefs.setInt(_lockoutCountKey, _lockoutCount);
    } catch (_) {}
  }

  /// The correct PIN was entered: attempt and lockout counters restart
  /// from zero (a vendor who remembers the PIN is not punished next
  /// week for one bad evening).
  Future<void> _resetLockout(SharedPreferences prefs) async {
    _failedAttempts = 0;
    _lockoutUntil = null;
    _lockoutCount = 0;
    try {
      await prefs.setInt(_attemptsKey, 0);
      await prefs.setInt(_lockoutUntilKey, 0);
      await prefs.setInt(_lockoutCountKey, 0);
    } catch (_) {}
  }

  Future<void> clearPin() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_key);
      await prefs.remove(_attemptsKey);
      await prefs.remove(_lockoutUntilKey);
      await prefs.remove(_lockoutCountKey);
    } catch (_) {}
    _hasPin = false;
    _unlocked = false;
    _failedAttempts = 0;
    _lockoutUntil = null;
    _lockoutCount = 0;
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
