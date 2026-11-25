import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/sync_service.dart';

/// Real Firebase email/password auth. There is no demo mode - the app only
/// works with a real vendor account. The session is cached so the app keeps
/// opening offline; syncing resumes automatically when internet returns.
class AuthProvider extends ChangeNotifier {
  /// Set by main() when Firebase.initializeApp() fails (bad google-services.json).
  static String? firebaseInitError;

  FirebaseAuth? _authInstance;
  FirebaseAuth? get _auth {
    try {
      _authInstance ??= FirebaseAuth.instance;
    } catch (_) {
      return null;
    }
    return _authInstance;
  }

  User? _user;
  bool _offlineSession = false;
  bool _restoring = true;
  bool busy = false;
  String? _cachedUid;

  User? get user => _user;
  bool get offlineSession => _offlineSession;
  bool get restoring => _restoring;
  bool get loggedIn => _user != null || _offlineSession;
  String? get uid => _user?.uid ?? _cachedUid;

  Future<void> restore() async {
    try {
      _user = _auth?.currentUser;
    } catch (_) {}
    final prefs = await SharedPreferences.getInstance();
    _cachedUid = prefs.getString('cached_uid');
    if (_user == null && _cachedUid != null) {
      // Signed in before, currently offline: keep working locally.
      _offlineSession = true;
    }
    _restoring = false;
    notifyListeners();
  }

  Future<void> _cacheUid(String? uid) async {
    _cachedUid = uid;
    final prefs = await SharedPreferences.getInstance();
    if (uid == null) {
      await prefs.remove('cached_uid');
    } else {
      await prefs.setString('cached_uid', uid);
    }
  }

  Future<String?> signIn(String email, String password) async {
    final auth = _auth;
    if (auth == null) return _configError();
    busy = true;
    notifyListeners();
    try {
      final cred = await auth.signInWithEmailAndPassword(
        email: email.trim(),
        password: password,
      );
      _user = cred.user;
      _offlineSession = false;
      await _cacheUid(_user?.uid);
      return null;
    } on FirebaseAuthException catch (e) {
      return _authMessage(e);
    } catch (_) {
      return 'Could not reach Firebase. Check your internet connection.';
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<String?> register(String email, String password) async {
    final auth = _auth;
    if (auth == null) return _configError();
    busy = true;
    notifyListeners();
    try {
      final cred = await auth.createUserWithEmailAndPassword(
        email: email.trim(),
        password: password,
      );
      _user = cred.user;
      _offlineSession = false;
      await _cacheUid(_user?.uid);
      await _ensureAccountDoc(_user!.uid);
      return null;
    } on FirebaseAuthException catch (e) {
      return _authMessage(e);
    } catch (_) {
      return 'Could not reach Firebase. Check your internet connection.';
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<String?> sendReset(String email) async {
    final auth = _auth;
    if (auth == null) return _configError();
    try {
      await auth.sendPasswordResetEmail(email: email.trim());
      return null;
    } on FirebaseAuthException catch (e) {
      return _authMessage(e);
    } catch (_) {
      return 'Could not reach Firebase. Check your internet connection.';
    }
  }

  Future<void> signOut() async {
    SyncService.I.detach();
    await _cacheUid(null);
    try {
      await _auth?.signOut();
    } catch (_) {}
    _user = null;
    _offlineSession = false;
    notifyListeners();
  }

  /// Creates vendors/{uid}/account/main with subscription fields the first
  /// time a vendor registers. Defaults to an active 30-day trial, a strict
  /// maximum of 2 phones per email - ready for future Razorpay
  /// subscription management.
  Future<void> _ensureAccountDoc(String uid) async {
    try {
      final ref = FirebaseFirestore.instance.doc('vendors/$uid/account/main');
      final snap = await ref.get(const GetOptions(source: Source.server));
      if (!snap.exists) {
        final now = DateTime.now().millisecondsSinceEpoch;
        await ref.set({
          'isActive': true,
          'expiryDate': now + 30 * 24 * 3600 * 1000,
          'maxDevices': 2,
          'plan': 'trial',
          'createdAt': now,
          'updatedAt': now,
        });
      }
    } catch (_) {}
  }

  String _configError() =>
      'Firebase is not configured. Replace android/app/google-services.json with your real Firebase file (see README).';

  String _authMessage(FirebaseAuthException e) {
    switch (e.code) {
      case 'invalid-email':
        return 'That email address looks invalid.';
      case 'user-not-found':
        return 'No account found with this email. Create one first.';
      case 'wrong-password':
      case 'invalid-credential':
        return 'Wrong email or password.';
      case 'email-already-in-use':
        return 'This email is already registered. Please sign in.';
      case 'weak-password':
        return 'Password must be at least 6 characters.';
      case 'network-request-failed':
        return 'No internet connection. Connect and try again.';
      case 'too-many-requests':
        return 'Too many attempts. Please wait a moment and try again.';
      default:
        return e.message ?? 'Authentication failed. Please try again.';
    }
  }
}
