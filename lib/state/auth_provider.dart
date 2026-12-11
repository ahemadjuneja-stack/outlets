import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/account_deletion.dart';
import '../data/crash_reporter.dart';
import '../data/device_session.dart';
import '../data/local_db.dart';
import '../data/pin_service.dart';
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

/// Real Firebase Google Sign-In. There is no demo mode - the app only
/// works with a real vendor account. The session is cached so the app keeps
/// opening offline; syncing resumes automatically when internet returns.
/// Email/password registration has been removed from the app (Google only).
class AuthProvider extends ChangeNotifier {
  AuthProvider() {
    // Admin removed this phone: DeviceSession sees the doc disappear and
    // ends the local session. signOutCleanup is harmless (doc already gone).
    DeviceSession.onRemoteSignOut = () {
      signOut();
    };
  }

  /// Resolved when Firebase.initializeApp() has finished (success OR
  /// failure - see [markFirebaseReady]). restore() waits for it so the
  /// auth state is read AFTER Firebase exists, but the UI never blocks
  /// on it: the app opens on local data and the session restores in the
  /// background (v2 offline-first startup). Only main.dart calls
  /// [beginFirebaseInit] - tests never do, so restore() does not wait.
  static Completer<void>? _firebaseReady;

  static void beginFirebaseInit() {
    _firebaseReady ??= Completer<void>();
  }

  static void resetFirebaseReadyForTest() {
    _firebaseReady = null;
  }

  /// Called by main.dart the moment Firebase init finished (ok or not).
  static void markFirebaseReady() {
    (_firebaseReady ??= Completer<void>()).complete();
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

  /// Session-restore marker. TRUE while the vendor is signed in; an
  /// EXPLICIT sign-out flips it to false ("this human chose to leave -
  /// do not pull them back in"). A fresh install or a CLEARED app data
  /// has no value at all - which is exactly the state where a silent
  /// Google re-login is wanted (the vendor never chose to sign out;
  /// the device just lost its local session). Admin revocation ends in
  /// signOut() too, so revoked phones stay on the login screen.
  static const String _restoreArmedPref = 'session_restore_armed';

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
  /// yet. The root gate shows the outlet-detail screen (with a Skip
  /// option). Offline sessions are never blocked.
  bool _needsProfileSetup = false;
  bool get needsProfileSetup =>
      _user != null && !_offlineSession && _needsProfileSetup;

  Future<void> restore() async {
    // v2 startup: NO splash screen - the UI is already showing local
    // data. Firebase may still be initializing concurrently (the old
    // code raced restore() against init and could miss the persisted
    // Firebase user entirely). Wait for it - bounded, so a broken
    // config still falls through to the offline-session path. (Only
    // production main() calls beginFirebaseInit; tests skip the wait.)
    final ready = _firebaseReady;
    if (ready != null) {
      try {
        await ready.future.timeout(const Duration(seconds: 6));
      } catch (_) {}
    }
    try {
      _user = _auth?.currentUser;
    } catch (_) {}
    final prefs = await SharedPreferences.getInstance();
    _cachedUid = prefs.getString('cached_uid');
    _cachedEmail = prefs.getString('cached_email');
    _googleSignIn = prefs.getBool(_googleSignInPref) ?? false;
    if (_user == null && _cachedUid == null) {
      // Fresh install, app UPDATE that reset the auth state, or a
      // CLEARED app data: no Firebase session and no local cache. The
      // vendor's Google account is still on the phone (Play Services
      // keeps it outside the app sandbox), so quietly sign them back in
      // instead of demanding a manual login - unless they explicitly
      // signed out (armed == false) earlier on this install.
      if (prefs.getBool(_restoreArmedPref) != false) {
        await _trySilentGoogleRestore();
      }
    }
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

  /// Silent Google re-login for the fresh/cleared state (app data wiped
  /// by an uninstall-reinstall update, or a cleared-data reset).
  ///
  /// IMPORTANT: this must NEVER use the INTERACTIVE `authenticate()` -
  /// that pops a full account picker at app launch, and any dismissal
  /// lands the vendor on the login screen (the reported "signed out
  /// after update" state). It uses `attemptLightweightAuthentication()`,
  /// which restores a previously authorized account with NO UI on
  /// returning devices, and retries once on a transient failure (the
  /// phone is often still connecting to the network right after an
  /// update install). Every failure is REPORTED (feature:
  /// 'auth-restore') instead of silently swallowed, and the flow falls
  /// back to the normal login screen - never an error, never a hang.
  Future<void> _trySilentGoogleRestore() async {
    Object? lastError;
    StackTrace? lastStack;
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final err = await _googleSignInFlow(silent: true);
        if (err == null) return; // session restored
        if (err == _noSilentAccount) return; // nothing to restore - normal
        // Remaining error strings are build-config issues (missing
        // SHA-1 etc.): a retry cannot help, fall to the login screen.
        return;
      } catch (e, s) {
        lastError = e;
        lastStack = s;
      }
      if (attempt == 0) {
        // One bounded retry: a just-updated phone may not have its
        // network fully up yet when the app auto-restarts.
        await Future<void>.delayed(const Duration(seconds: 2));
      }
    }
    if (lastError != null) {
      // Transient failures are REPORTED, not silently swallowed.
      await CrashReporter.record(lastError, lastStack,
          feature: 'auth-restore');
    }
  }

  /// Sentinel returned by the silent flow when no previously authorized
  /// account exists on this device - a normal, non-error outcome.
  static const String _noSilentAccount = 'no-silent-account';

  /// The Google sign-in flow WITHOUT any busy-state handling (the
  /// interactive login screen wraps it with busy; the silent restore
  /// runs it bare). Returns null on success, a clean message on a
  /// handled failure, and rethrows platform exceptions it does not
  /// recognize.
  ///
  /// [silent] = true is the STARTUP restore: it only accepts an account
  /// that is restored WITHOUT any UI (no picker, no One-Tap prompt) -
  /// exactly what `attemptLightweightAuthentication()` gives on
  /// returning devices. Anything else (an account that needs choosing)
  /// is left to the interactive login screen.
  Future<String?> _googleSignInFlow({bool silent = false}) async {
    final auth = _auth;
    if (auth == null) return _configError();
    final gsi = GoogleSignIn.instance;
    if (!_gsiInitialized) {
      await gsi.initialize();
      _gsiInitialized = true;
    }
    final GoogleSignInAccount? account;
    if (silent) {
      // Restore-only: `attemptLightweightAuthentication` returns null
      // when this device has no silent (previously authorized) account
      // - NOT an error, the login screen takes over. It never pops the
      // full interactive picker the way authenticate() does.
      // (May be a null Future on some platforms - handle both.)
      account = await gsi.attemptLightweightAuthentication()
          ?.timeout(const Duration(seconds: 12));
      if (account == null) return _noSilentAccount;
    } else {
      final GoogleSignInAccount interactive;
      try {
        // v7 API: authenticate() throws instead of returning null.
        interactive = await gsi.authenticate();
      } on GoogleSignInException catch (e) {
        final code = e.code.name.toLowerCase();
        if (code.contains('cancel')) return null; // user closed the picker
        rethrow;
      }
      account = interactive;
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
    await _setRestoreArmed(true);
    await _ensureAccountDoc(_user!.uid);
    // Login email only. Google vendors skip the setup screen and go
    // straight into the app, so any missing business profile stays
    // empty until they choose to fill it in later.
    await _stampProfile(_user!.uid, (_user?.email ?? '').toLowerCase(), null);
    // Registered vendors go straight into the app; brand-new Google
    // users land on the business-profile setup screen instead of an
    // empty workspace.
    await _refreshProfileSetupFlag();
    return null;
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
          SyncService.emptyRepullKey,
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

  /// Arms / disarms the silent session restore (see [_restoreArmedPref]).
  Future<void> _setRestoreArmed(bool value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_restoreArmedPref, value);
    } catch (_) {}
  }

  /// Google Sign-In accounts differ per build: until the Firebase
  /// console has the release SHA-1 + a re-downloaded
  /// google-services.json baked into the app, every Google attempt
  /// fails (ApiException / empty idToken). One clear, non-technical
  /// message covers that.
  static const String _googleSetupMsg =
      'Google Sign-In is not ready on this build yet. Please update the app or contact support.';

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
      final err = await _googleSignInFlow();
      if (err != null) return err;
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
      return 'Google Sign-In failed. Please try again.';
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
      return 'Google Sign-In failed. Please try again.';
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  /// Saves the outlet details collected after the first Google sign-in.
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
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove(_profileSkipKey(user.uid));
      } catch (_) {}
      return null;
    } catch (_) {
      return 'Could not save your profile. Check your internet connection and try again.';
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  /// "Skip for now" on the outlet-detail screen. Remembered per vendor so
  /// the app does not ask again on every launch; the details can still be
  /// filled later.
  Future<void> skipProfileSetup() async {
    final uid = this.uid;
    if (uid != null) {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool(_profileSkipKey(uid), true);
      } catch (_) {}
    }
    _needsProfileSetup = false;
    notifyListeners();
  }

  static String _profileSkipKey(String uid) => 'profile_setup_skipped_$uid';

  /// Re-reads vendors/{uid}/account/main and shows the outlet-detail
  /// screen while the saved profile is incomplete. A vendor who tapped
  /// "Skip" is not asked again. Unreadable (offline / new doc) never
  /// blocks the vendor.
  Future<void> _refreshProfileSetupFlag() async {
    final user = _user;
    if (user == null) {
      _needsProfileSetup = false;
      return;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_profileSkipKey(user.uid)) == true) {
        _needsProfileSetup = false;
        return;
      }
      final snap = await FirebaseFirestore.instance
          .doc('vendors/${user.uid}/account/main')
          .get(const GetOptions(source: Source.server));
      _needsProfileSetup = !_profileComplete(snap.data());
    } catch (_) {
      // Offline / rules hiccup: do not lock the vendor out of the app.
      _needsProfileSetup = false;
    }
  }

  static bool _profileComplete(Map<String, dynamic>? d) {
    if (d == null) return false;
    bool filled(String key) => ((d[key] as String?) ?? '').trim().isNotEmpty;
    // 'name' = outlet/business name. Brand-new Google users return false.
    return filled('name') && filled('city') && filled('phone');
  }

  /// Deletes the vendor's account and ALL data (Play Store requirement).
  ///
  /// Order (crash-safe and abuse-safe):
  ///   1. Re-verify the SAME Google account (Firebase needs a recent
  ///      login for user.delete()).
  ///   2. STOP the sync engine and wait for any in-flight run, so no
  ///      sync write can re-create documents this deletion removes.
  ///   3. STOP the device heartbeat + doc listener and suppress the
  ///      remote-sign-out callback: OUR OWN deletion makes the device
  ///      doc disappear, which must NOT be mistaken for an admin
  ///      removal (it would sign out mid-flow and fight the deletion).
  ///   4. Delete the cloud subtree (AccountDeletionService - each step
  ///      is idempotent, so a failed run completes when re-run).
  ///   5. Wipe local data, then user.delete().
  ///
  /// Returns null on success, or a clean message on failure. On failure
  /// the vendor simply taps delete again: every step either no-ops or
  /// finishes what a previous attempt left behind.
  Future<String?> deleteAccount() async {
    final user = _user;
    if (user == null) return 'Not signed in.';
    busy = true;
    notifyListeners();
    try {
      final gsi = GoogleSignIn.instance;
      if (!_gsiInitialized) {
        await gsi.initialize();
        _gsiInitialized = true;
      }
      final GoogleSignInAccount account;
      try {
        account = await gsi.authenticate();
      } on GoogleSignInException catch (e) {
        if (e.code.name.toLowerCase().contains('cancel')) {
          return 'Account deletion was cancelled.';
        }
        rethrow;
      }
      final idToken = account.authentication.idToken;
      if (idToken == null || idToken.isEmpty) return _googleSetupMsg;

      // Re-authenticate so Firebase accepts delete() (requires-recent-login).
      await user.reauthenticateWithCredential(
        GoogleAuthProvider.credential(idToken: idToken),
      );

      // Stop the sync engine FIRST and drain any in-flight run: while
      // the loop is alive a push can re-upload documents that this
      // deletion has just removed, resurrecting the account's data.
      await SyncService.I.shutdown();

      // Stop the heartbeat + device-doc listener and suppress the
      // remote-sign-out callback: our OWN deletion removes the device
      // doc, and without this the listener would call signOut() in the
      // middle of the flow (freeing slots, wiping prefs, signing out
      // Firebase before user.delete() can run).
      await DeviceSession.I.stopForSelfDeletion();

      // Cloud next: if this fails, the account is still intact and the
      // vendor can retry instead of losing the login while data remains.
      await AccountDeletionService.deleteCloudData(user.uid);

      // Local data: database, photos, sync state, PIN and preferences.
      try {
        await LocalDb.I.wipeAll();
      } catch (_) {}
      SyncService.I.detach();
      try {
        await PinService.I.clearPin();
      } catch (_) {}
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.clear();
      } catch (_) {}
      await user.delete();

      // Local session cleanup happens directly - NOT via signOut():
      // the sign-out path would try to free the device slot (already
      // deleted above) and can only interfere with a finished deletion.
      _user = null;
      _offlineSession = false;
      _needsProfileSetup = false;
      _cachedUid = null;
      _cachedEmail = null;
      _googleSignIn = false;
      // user.delete() already ended the Firebase session; this clears
      // any residue of it locally. It is NOT the AuthProvider.signOut()
      // flow (no DeviceSession cleanup - the whole subtree is gone).
      try {
        await _auth?.signOut();
      } catch (_) {}
      return null;
    } on FirebaseAuthException catch (e) {
      await _resumeAfterFailedDeletion(user.uid);
      if (e.code == 'requires-recent-login') {
        return 'For your security, sign in with Google again, then try to delete.';
      }
      if (e.code == 'network-request-failed') {
        return 'No internet connection. Connect and try again.';
      }
      return 'Could not delete the account. Check your internet connection and try again.';
    } catch (_) {
      await _resumeAfterFailedDeletion(user.uid);
      return 'Could not delete the account. Check your internet connection and try again.';
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  /// Restores the background services a failed deletion stopped (sync
  /// loop, device heartbeat, remote-sign-out listener). The deletion
  /// itself is idempotent, so a retry simply finishes the job.
  Future<void> _resumeAfterFailedDeletion(String uid) async {
    try {
      SyncService.I.attach(uid);
    } catch (_) {}
    try {
      await DeviceSession.I.resumeAfterFailedDeletion(uid);
    } catch (_) {}
  }

  /// Google re-verification for sensitive local actions (currently the
  /// "Forgot PIN" reset). Returns true ONLY after the human proved they
  /// still own the vendor's Google account:
  ///
  ///   1. The Google session on this device is signed OUT first, so the
  ///      following authenticate() ALWAYS shows the account picker - a
  ///      real re-verification, never a silent reuse of this run's login.
  ///   2. The chosen account's idToken re-authenticates Firebase.
  ///   3. The account must be the SAME one signed into the app.
  ///
  /// Nothing is signed out of the app and NO local data is touched: the
  /// caller (PIN reset) only receives true/false and decides itself.
  /// Cancelling the picker is simply false.
  Future<bool> verifyGoogleIdentity() async {
    try {
      final gsi = GoogleSignIn.instance;
      if (!_gsiInitialized) {
        await gsi.initialize();
        _gsiInitialized = true;
      }
      // Force the account picker: authenticate() alone would silently
      // return the account this app run already holds, which is NOT a
      // re-verification by the human in front of the screen.
      try {
        await gsi.signOut();
      } catch (_) {}
      final GoogleSignInAccount account;
      try {
        account = await gsi.authenticate();
      } on GoogleSignInException catch (e) {
        final code = e.code.name.toLowerCase();
        if (code.contains('cancel')) return false; // user backed out
        rethrow;
      }
      final idToken = account.authentication.idToken;
      if (idToken == null || idToken.isEmpty) return false;

      final user = _user;
      // The verified Google account must be the vendor's own account -
      // any other Google login on this phone proves nothing.
      if (user != null &&
          account.email.toLowerCase() != (user.email ?? '').toLowerCase()) {
        return false;
      }
      if (user != null) {
        await user.reauthenticateWithCredential(
          GoogleAuthProvider.credential(idToken: idToken),
        );
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> signOut() async {
    SyncService.I.detach();
    // Free this phone's login slot BEFORE the Firebase session ends
    // (the device doc lives under the vendor's own subtree).
    await DeviceSession.I.signOutCleanup(uid);
    await _cacheUid(null);
    await _setGoogleSignIn(false);
    // The USER chose to sign out: keep them out. The silent restore in
    // restore() only runs while this marker is not explicitly false
    // (it is absent again after a data clear / reinstall).
    await _setRestoreArmed(false);
    _needsProfileSetup = false;
    try {
      await _auth?.signOut();
    } catch (_) {}
    _user = null;
    _offlineSession = false;
    notifyListeners();
  }

  /// Creates vendors/{uid}/account/main with subscription fields the first
  /// time a vendor registers. Defaults to an active 30-day trial and a
  /// strict maximum of 2 phones per email. Renewals are handled outside
  /// the app (no payment SDK in the app).
  ///
  /// ONE TRIAL PER GOOGLE EMAIL: the trial account doc and the
  /// trialClaims/{lowercased email} record are written in the SAME batch.
  /// The security rules require the claim (getAfter) exactly when the
  /// account doc is created, and the claim can never be updated or
  /// deleted by the owner - so deleting the account (or even the whole
  /// Firebase user) and signing back in with the same Google email can
  /// never mint a second trial.
  ///
  /// Vendors whose account doc ALREADY exists (registered before this
  /// rule) get their claim backfilled instead - a single record write,
  /// no new trial is minted by it.
  Future<void> _ensureAccountDoc(String uid) async {
    try {
      final fs = FirebaseFirestore.instance;
      final ref = fs.doc('vendors/$uid/account/main');
      final snap = await ref.get(const GetOptions(source: Source.server));
      final email = (_user?.email ?? '').trim();
      if (!snap.exists) {
        if (email.isEmpty) return; // no email -> rules cannot mint a trial
        final now = DateTime.now().millisecondsSinceEpoch;
        final key = email.toLowerCase();
        final batch = fs.batch();
        // The claim MUST land in the same batch as the trial doc - the
        // rules reject either write alone.
        batch.set(fs.doc('trialClaims/$key'), {
          'email': key,
          'uid': uid,
          'createdAt': now,
        });
        batch.set(ref, {
          'isActive': true,
          'expiryDate': now + 30 * 24 * 3600 * 1000,
          'maxDevices': 2,
          'plan': 'trial',
          'createdAt': now,
          'updatedAt': now,
        });
        await batch.commit();
      } else {
        await _backfillTrialClaim(uid, email);
      }
    } catch (_) {}
  }

  /// One-time backfill: an account that predates the trial-claim rule
  /// gets its trialClaims record now (the rules allow this single create
  /// for an EXISTING account). This is what closes the loophole for OLD
  /// vendors too: once the claim exists, even they cannot delete the
  /// account and re-register for a second trial.
  Future<void> _backfillTrialClaim(String uid, String email) async {
    final trimmed = email.trim();
    if (trimmed.isEmpty) return;
    final key = trimmed.toLowerCase();
    final fs = FirebaseFirestore.instance;
    try {
      final snap = await fs.doc('trialClaims/$key').get(
          const GetOptions(source: Source.server));
      if (snap.exists) return; // already claimed / already backfilled
      await fs.doc('trialClaims/$key').set({
        'email': key,
        'uid': uid,
        'createdAt': DateTime.now().millisecondsSinceEpoch,
      });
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
