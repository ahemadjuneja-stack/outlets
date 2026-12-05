import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/device_session.dart';
import '../data/local_db.dart';
import '../data/sync_service.dart';

/// Vendor profile collected at registration. [name] is the OUTLET /
/// business name (what the admin console lists), [ownerName] the contact
/// person, so the admin knows who is who - not just an email string.
class VendorProfile {
  final String name;
  final String ownerName;
  final String city;
  final String phone;
  const VendorProfile({
    required this.name,
    this.ownerName = '',
    required this.city,
    required this.phone,
  });

  Map<String, dynamic> toMap() => {
        'name': name,
        if (ownerName.isNotEmpty) 'ownerName': ownerName,
        'city': city,
        'phone': phone,
      };
}

/// Real Firebase email/password auth. There is no demo mode - the app only
/// works with a real vendor account. The session is cached so the app keeps
/// opening offline; syncing resumes automatically when internet returns.
class AuthProvider extends ChangeNotifier {
  AuthProvider() {
    // Admin removed this phone: DeviceSession sees the doc disappear and
    // ends the local session. signOutCleanup is harmless (doc already gone).
    DeviceSession.onRemoteSignOut = () {
      signOut();
    };
  }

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

  /// True when the active session came from Google Sign-In. Google
  /// accounts are verified by definition, so these vendors skip BOTH the
  /// Verify Email gate and the first-time business-profile setup gate and
  /// land straight in the app. Persisted so it survives restarts and
  /// offline session restores.
  static const String _googleSignInPref = 'auth_google_signin';
  bool _googleSignIn = false;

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
  /// Google vendors are exempt (verified by definition) and go straight
  /// into the app. Offline sessions keep working: Firebase already
  /// persisted the verified flag at sign-in time.
  bool get needsEmailVerification =>
      !_googleSignIn && _user != null && !_offlineSession && !_user!.emailVerified;

  /// True while a signed-in ONLINE user has no saved business profile
  /// yet (pre-profile email/password vendor). The root gate then shows the
  /// New User Registration screen. Google vendors skip this gate too and
  /// go straight into the workspace. Offline sessions are never blocked.
  bool _needsProfileSetup = false;
  bool get needsProfileSetup =>
      !_googleSignIn && _user != null && !_offlineSession && _needsProfileSetup;

  Future<void> restore() async {
    try {
      _user = _auth?.currentUser;
    } catch (_) {}
    final prefs = await SharedPreferences.getInstance();
    _cachedUid = prefs.getString('cached_uid');
    _cachedEmail = prefs.getString('cached_email');
    _googleSignIn = prefs.getBool(_googleSignInPref) ?? false;
    if (_user == null && _cachedUid == null) _googleSignIn = false;
    if (_user == null && _cachedUid != null) {
      // Signed in before, currently offline: keep working locally.
      _offlineSession = true;
      await _ensureVendorOwnsDevice(_cachedUid!, prefs);
    } else if (_user != null) {
      // Online session restored - make sure the local cache still
      // belongs to this vendor.
      await _ensureVendorOwnsDevice(_user!.uid, prefs);
      // Re-check profile completeness (a Google vendor who closed the
      // app mid-setup opens straight back onto the setup screen).
      await _refreshProfileSetupFlag();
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
          // Old client-clock cursors.
          'lastPull_categories',
          'lastPull_subcategories',
          'lastPull_products',
          'lastPull_orders',
          // New server-clock cursors + the one-time re-pull flag: the
          // next vendor must re-pull everything for its own subtree.
          ...SyncService.cursorKeys,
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

  /// Persists whether the active session came from Google, so both root
  /// gates stay open for Google vendors across restarts.
  Future<void> _setGoogleSignIn(bool value) async {
    _googleSignIn = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_googleSignInPref, value);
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
      await _setGoogleSignIn(false);
      // Stamp the login email on the account doc so the admin console
      // can list every vendor by email.
      await _stampProfile(_user!.uid, email.trim().toLowerCase(), null);
      // Pre-profile vendors (registered before profile collection) are
      // routed to the setup screen after signing in.
      await _refreshProfileSetupFlag();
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
      await _setGoogleSignIn(false);
      try {
        await _user!.updateDisplayName(profile.name);
      } catch (_) {}
      // The verification email - this is the "OTP" the vendor receives.
      try {
        await _user!.sendEmailVerification();
      } catch (_) {}
      await _ensureAccountDoc(_user!.uid);
      final ok = await _stampProfile(
          _user!.uid, email.trim().toLowerCase(), profile);
      // If the profile could NOT be saved (no internet / rules), the
      // vendor is sent through the setup screen after verifying, so the
      // profile is never silently lost.
      _needsProfileSetup = !ok;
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

  /// Google Sign-In accounts differ per build: until the Firebase
  /// console has the release SHA-1 + a re-downloaded
  /// google-services.json baked into the app, every Google attempt
  /// fails (ApiException / empty idToken). One clear, non-technical
  /// message covers that - the email+password path always works.
  static const String _googleSetupMsg =
      'Google Sign-In is not ready on this build yet. Please use email and password.';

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
  /// so this path skips BOTH the Verify Email gate and the first-time
  /// business-profile setup gate - the vendor lands straight in the app.
  /// Falls back with a clean message when Google Sign-In is not set up
  /// yet (missing SHA fingerprint in Firebase / Google provider disabled).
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
        return _googleSetupMsg;
      }
      final cred = await auth.signInWithCredential(
        GoogleAuthProvider.credential(idToken: idToken),
      );
      _user = cred.user;
      _offlineSession = false;
      await _ensureVendorOwnsDevice(_user!.uid);
      await _cacheUid(_user?.uid, _user?.email);
      await _setGoogleSignIn(true);
      await _ensureAccountDoc(_user!.uid);
      // Login email only. Google vendors skip the setup screen and go
      // straight into the app, so any missing business profile stays
      // empty until they choose to fill it in later.
      await _stampProfile(
          _user!.uid, (_user?.email ?? '').toLowerCase(), null);
      // Registered vendors go straight into the app; brand-new Google
      // users land on the business-profile setup screen instead of an
      // empty workspace.
      await _refreshProfileSetupFlag();
      return null;
    } on FirebaseAuthException catch (e) {
      return _authMessage(e);
    } on GoogleSignInException catch (e) {
      // Google-level failures BEFORE/AFTER the Firebase exchange:
      // cancelled (silent), network, or anything else - never a raw
      // SDK dump (it can contain internal details).
      final code = e.code.name.toLowerCase();
      if (code.contains('cancel')) return null;
      if (code.contains('network') || code.contains('timeout')) {
        return 'No internet connection. Connect and try again.';
      }
      return 'Google Sign-In failed. Please try again, or use email and password.';
    } catch (e) {
      final s = e.toString();
      if (s.contains('ApiException') || s.contains('DEVELOPER_ERROR') ||
          s.contains('developer error') || s.contains('serverClientId') ||
          s.contains('server client id')) {
        return _googleSetupMsg;
      }
      if (s.contains('network') || s.contains('timeout')) {
        return 'No internet connection. Connect and try again.';
      }
      return 'Google Sign-In failed. Please try email and password.';
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  /// Retained for older flows that still show the business-profile setup
  /// screen. Google sign-ins now go straight into the app, so this is
  /// normally unused.
  Future<String?> completeGoogleRegistration(VendorProfile profile) async {
    final user = _user;
    if (user == null) return 'Not signed in.';
    busy = true;
    notifyListeners();
    try {
      final ok = await _stampProfile(
          user.uid, (user.email ?? '').toLowerCase(), profile);
      if (!ok) {
        return 'Could not save your profile. Check your internet connection and try again.';
      }
      _needsProfileSetup = false;
      return null;
    } catch (_) {
      return 'Could not save your profile. Check your internet connection and try again.';
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  /// Re-reads vendors/{uid}/account/main and lifts the setup flag while
  /// the saved profile is incomplete. Unreadable (offline / new doc)
  /// never blocks the vendor.
  Future<void> _refreshProfileSetupFlag() async {
    final user = _user;
    if (user == null || _googleSignIn) {
      _needsProfileSetup = false;
      return;
    }
    try {
      final snap = await FirebaseFirestore.instance
          .doc('vendors/${user.uid}/account/main')
          .get(const GetOptions(source: Source.server));
      _needsProfileSetup = snap.exists && !_profileComplete(snap.data());
    } catch (_) {
      // Offline / rules hiccup: do not lock the vendor out of the app.
      _needsProfileSetup = false;
    }
  }

  static bool _profileComplete(Map<String, dynamic>? d) {
    if (d == null) return false;
    bool filled(String key) => ((d[key] as String?) ?? '').trim().isNotEmpty;
    // 'name' = outlet/business name. Pre-profile vendors (no fields)
    // and brand-new Google users return false.
    return filled('name') && filled('city') && filled('phone');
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
    await _setGoogleSignIn(false);
    _needsProfileSetup = false;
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

  /// Creates the standard 30-day trial when a signed-in vendor has no
  /// account doc (e.g. an old install, or a doc deleted by mistake).
  /// Returns true only when the doc exists afterwards; the subscription
  /// gate blocks instead of granting unlimited access when it fails.
  Future<bool> createTrialAccountIfMissing() async {
    final uid = this.uid;
    if (uid == null) return false;
    final ref = FirebaseFirestore.instance.doc('vendors/$uid/account/main');
    try {
      final snap = await ref.get(const GetOptions(source: Source.server));
      if (snap.exists) return true;
      await _ensureAccountDoc(uid);
      final after = await ref.get(const GetOptions(source: Source.server));
      return after.exists;
    } catch (_) {
      return false;
    }
  }

  /// Keeps the login email + registration profile (outlet name /
  /// owner / city / phone) on vendors/{uid}/account/main (merge) so the
  /// admin console can show who is who. Existing docs are untouched
  /// apart from these fields. [profile] may be null (plain sign-in: email
  /// stamp only). Returns false when the write failed, so callers can
  /// re-route to the setup screen instead of silently losing the data.
  Future<bool> _stampProfile(
      String uid, String email, VendorProfile? profile) async {
    try {
      final data = <String, dynamic>{
        'email': email,
        'updatedAt': DateTime.now().millisecondsSinceEpoch,
      };
      if (profile != null) {
        if (profile.name.isNotEmpty) data['name'] = profile.name;
        if (profile.ownerName.isNotEmpty) data['ownerName'] = profile.ownerName;
        if (profile.city.isNotEmpty) data['city'] = profile.city;
        if (profile.phone.isNotEmpty) data['phone'] = profile.phone;
      }
      await FirebaseFirestore.instance
          .doc('vendors/$uid/account/main')
          .set(data, SetOptions(merge: true));
      return true;
    } catch (_) {
      return false;
    }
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
