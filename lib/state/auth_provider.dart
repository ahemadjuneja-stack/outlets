import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/device_session.dart';
import '../data/local_db.dart';
import '../data/sync_service.dart';

/// Vendor profile collected at registration (name / city / phone) so the
/// admin console knows who is who - not just an email string.
class VendorProfile {
  final String name;
  final String city;
  final String phone;
  const VendorProfile({required this.name, required this.city, required this.phone});

  Map<String, dynamic> toMap() => {'name': name, 'city': city, 'phone': phone};
}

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

  /// GoogleSignIn.initialize() must run exactly once per app launch.
  static bool _gsiInitialized = false;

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

  /// True when the signed-in user is ONLINE but their email is still
  /// unverified. The root gate blocks the app on the Verify Email screen
  /// while this is true - a fake/unverifiable email can no longer get in.
  /// (Offline sessions keep working: Firebase already persisted the
  /// verified flag at sign-in time.)
  bool get needsEmailVerification =>
      _user != null && !_offlineSession && !_user!.emailVerified;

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
      // Unverified sign-ins are accepted at Firebase level, but the root
      // Verify Email gate keeps them OUT of the app until they verify.
      try {
        await _user!.reload();
        _user = _auth?.currentUser ?? _user;
      } catch (_) {}
      await _ensureVendorOwnsDevice(_user!.uid);
      await _cacheUid(_user?.uid, _user?.email);
      // Stamp the login email on the account doc so the admin console
      // can list every vendor by email.
      await _stampProfile(_user!.uid, email.trim().toLowerCase(), null);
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

  /// Registration with a real profile (name / city / phone / email).
  /// The account is created but NOT let into the app yet: Firebase sends
  /// a verification email and the Verify Email gate stays up until the
  /// vendor taps the link in it. Fake emails never receive that link,
  /// so they can never get past the gate.
  Future<String?> register(
      VendorProfile profile, String email, String password) async {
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
      try {
        await _user!.updateDisplayName(profile.name);
      } catch (_) {}
      // The verification email - this is the "OTP" the vendor receives.
      try {
        await _user!.sendEmailVerification();
      } catch (_) {}
      await _ensureAccountDoc(_user!.uid);
      await _stampProfile(_user!.uid, email.trim().toLowerCase(), profile);
      return null;
    } on FirebaseAuthException catch (e) {
      // Signup failed: make sure no half-session lingers in the cache.
      try {
        await auth.signOut();
      } catch (_) {}
      _user = null;
      await _cacheUid(null);
      return _authMessage(e);
    } catch (_) {
      return 'Could not reach Firebase. Check your internet connection.';
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  /// Re-sends the verification email from the Verify Email screen.
  Future<String?> resendVerification() async {
    final user = _user;
    if (user == null) return 'Not signed in.';
    try {
      await user.sendEmailVerification();
      return null;
    } on FirebaseAuthException catch (e) {
      return _authMessage(e);
    } catch (_) {
      return 'Could not send the email. Check your internet connection.';
    }
  }

  /// "I've tapped the link" - reloads the Firebase user; if the email is
  /// now verified the gate opens by itself (notifyListeners).
  Future<bool> checkVerification() async {
    final user = _user;
    if (user == null) return false;
    try {
      await user.reload();
      _user = _auth?.currentUser ?? user;
      notifyListeners();
      return _user?.emailVerified ?? false;
    } catch (_) {
      return false;
    }
  }

  /// One-tap Google sign-in. Google accounts are verified by definition,
  /// so this path never sees the Verify Email gate. Falls back with a
  /// clean message when Google Sign-In is not set up yet (missing SHA
  /// fingerprint in Firebase / Google provider disabled).
  Future<String?> signInWithGoogle() async {
    final auth = _auth;
    if (auth == null) return _configError();
    busy = true;
    notifyListeners();
    try {
      final gsi = GoogleSignIn.instance;
      // v7: initialize() must be awaited exactly once per app run.
      if (!_gsiInitialized) {
        await gsi.initialize();
        _gsiInitialized = true;
      }
      final GoogleSignInAccount account;
      try {
        // v7 API: authenticate() throws instead of returning null.
        account = await gsi.authenticate();
      } on GoogleSignInException catch (e) {
        final code = e.code.name.toLowerCase();
        if (code.contains('cancel')) return null; // user closed the picker
        rethrow;
      }
      // v7 API: authentication is a synchronous property.
      final idToken = account.authentication.idToken;
      if (idToken == null || idToken.isEmpty) {
        return 'Google Sign-In setup incomplete. Please use email and password.';
      }
      final cred = await auth.signInWithCredential(
        GoogleAuthProvider.credential(idToken: idToken),
      );
      _user = cred.user;
      _offlineSession = false;
      await _ensureVendorOwnsDevice(_user!.uid);
      await _cacheUid(_user?.uid, _user?.email);
      await _ensureAccountDoc(_user!.uid);
      await _stampProfile(
        _user!.uid,
        (_user?.email ?? '').toLowerCase(),
        VendorProfile(
          name: _user?.displayName ?? account.displayName ?? '',
          city: '',
          phone: '',
        ),
      );
      return null;
    } on FirebaseAuthException catch (e) {
      return _authMessage(e);
    } catch (e) {
      final s = e.toString();
      if (s.contains('ApiException') || s.contains('DEVELOPER_ERROR') ||
          s.contains('developer error') || s.contains('serverClientId') ||
          s.contains('server client id')) {
        return 'Google Sign-In setup incomplete. Please use email and password.';
      }
      return 'Google Sign-In failed. Please try email and password.';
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

  /// Keeps the login email + registration profile (name / city / phone)
  /// on vendors/{uid}/account/main (merge) so the admin console can show
  /// who is who. Existing docs are untouched apart from these fields.
  /// [profile] may be null (plain sign-in: email stamp only).
  Future<void> _stampProfile(
      String uid, String email, VendorProfile? profile) async {
    try {
      final data = <String, dynamic>{
        'email': email,
        'updatedAt': DateTime.now().millisecondsSinceEpoch,
      };
      if (profile != null) {
        if (profile.name.isNotEmpty) data['name'] = profile.name;
        if (profile.city.isNotEmpty) data['city'] = profile.city;
        if (profile.phone.isNotEmpty) data['phone'] = profile.phone;
      }
      await FirebaseFirestore.instance
          .doc('vendors/$uid/account/main')
          .set(data, SetOptions(merge: true));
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
