import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/device_session.dart';
import '../data/local_db.dart';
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
  String? _cachedEmail;

  User? get user => _user;
  bool get offlineSession => _offlineSession;
  bool get restoring => _restoring;
  bool get loggedIn => _user != null || _offlineSession;
  String? get uid => _user?.uid ?? _cachedUid;

  /// Signed-in email (kept across offline restores) - used for admin
  /// access checks on the Settings screen.
  String? get email => _user?.email ?? _cachedEmail;

  Future<void> restore() async {
    try {
      _user = _auth?.currentUser;
    } catch (_) {}
    final prefs = await SharedPreferences.getInstance();
    _cachedUid = prefs.getString('cached_uid');
    _cachedEmail = prefs.getString('cached_email');
    if (_user == null && _cachedUid != null) {
      // Signed in before, currently offline: keep working locally.
      _offlineSession = true;
      await _ensureVendorOwnsDevice(_cachedUid!, prefs);
    } else if (_user != null) {
      // Online session restored - make sure the local cache still
      // belongs to this vendor.
      await _ensureVendorOwnsDevice(_user!.uid, prefs);
    }
    _restoring = false;
    notifyListeners();
  }

  /// Vendor isolation on shared phones. The local database and photo
  /// files belong to ONE vendor: when a DIFFERENT email signs in, the
  /// previous vendor's cached catalog/orders/photos are wiped (the cloud
  /// copy is untouched) and the sync cursors reset so the new vendor's
  /// data pulls down fresh. The same vendor signing back in keeps
  /// everything as it was.
  Future<void> _ensureVendorOwnsDevice(String uid, [SharedPreferences? prefs]) async {
    try {
      final p = prefs ?? await SharedPreferences.getInstance();
      final owner = p.getString('db_owner_uid');
      if (owner == uid) return;
      if (owner != null) {
        // A different vendor used this phone before - wipe the cache.
        await LocalDb.I.wipeAll();
        for (final k in [
          'lastPull_categories',
          'lastPull_subcategories',
          'lastPull_products',
          'lastPull_orders',
          'ota_github_etag_v2',
        ]) {
          await p.remove(k);
        }
      }
      await p.setString('db_owner_uid', uid);
    } catch (_) {}
  }

  Future<void> _cacheUid(String? uid, [String? email]) async {
    _cachedUid = uid;
    _cachedEmail = email;
    final prefs = await SharedPreferences.getInstance();
    if (uid == null) {
      await prefs.remove('cached_uid');
      await prefs.remove('cached_email');
    } else {
      await prefs.setString('cached_uid', uid);
      if (email != null) await prefs.setString('cached_email', email);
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
      await _ensureVendorOwnsDevice(_user!.uid);
      await _cacheUid(_user?.uid, _user?.email);
      // Stamp the login email on the account doc so the admin console
      // can list every vendor by email.
      await _stampAccountEmail(_user!.uid, email.trim().toLowerCase());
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
      await _ensureVendorOwnsDevice(_user!.uid);
      await _cacheUid(_user?.uid, _user?.email);
      await _ensureAccountDoc(_user!.uid);
      await _stampAccountEmail(_user!.uid, email.trim().toLowerCase());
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
    // Free this phone's login slot BEFORE the Firebase session ends
    // (the device doc lives under the vendor's own subtree).
    await DeviceSession.I.signOutCleanup(uid);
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

  /// Keeps the login email on vendors/{uid}/account/main (merge) so the
  /// admin console can show who is who. Existing docs are untouched
  /// apart from the email field.
  Future<void> _stampAccountEmail(String uid, String email) async {
    try {
      await FirebaseFirestore.instance
          .doc('vendors/$uid/account/main')
          .set({'email': email, 'updatedAt': DateTime.now().millisecondsSinceEpoch},
              SetOptions(merge: true));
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
        // Never surface the raw SDK message - it can contain internal
        // details. A clean retry hint is enough.
        return 'Login failed. Please check your details and try again.';
    }
  }
}
