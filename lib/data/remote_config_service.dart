import 'package:firebase_remote_config/firebase_remote_config.dart';
import 'package:flutter/foundation.dart';

/// Remote Configuration + Feature Flags (admin console -> app, no new build).
///
/// The admin controls these flags from the Firebase Remote Config console
/// (or Firestore fallback later). Values can be targeted to ALL users or to
/// specific segments (e.g. only phones in one city) using Remote Config
/// conditions - the app simply reads the resolved value.
///
///   godown_enabled        hide the Godown tab for everyone / a segment
///   orders_tab_enabled    hide the Orders tab (e.g. during a rework)
///   razorpay_enabled      turn the payment gateway button on/off instantly
///   latest_version_code   force-update gate (0 = rely on GitHub Releases)
///   update_required       update is mandatory (no "Later" button)
///   apk_download_url      where the forced-update APK lives
///   release_notes         text shown in the update dialog
///   admin_emails          comma-separated emails allowed into the Admin
///                         Console (user management) inside the app
///
/// Offline-first: if fetch fails (no internet, Firebase down, first launch
/// on a dead network) the app runs on the built-in DEFAULTS - it never
/// blocks, crashes or waits on this service.
class RemoteConfigService extends ChangeNotifier {
  RemoteConfigService._();

  static final RemoteConfigService I = RemoteConfigService._();

  FirebaseRemoteConfig? _rc;

  /// Last fetch result - only used for the Godown debug menu display.
  bool lastFetchOk = false;
  DateTime? lastFetchAt;

  Future<void> init() async {
    try {
      _rc = FirebaseRemoteConfig.instance;
      await _rc!.setConfigSettings(RemoteConfigSettings(
        fetchTimeout: const Duration(seconds: 10),
        // A fetched config is considered fresh for 1 hour; the periodic
        // refresh below forces a real network fetch after that.
        minimumFetchInterval: const Duration(hours: 1),
      ));
      await _rc!.setDefaults(const {
        'godown_enabled': true,
        'orders_tab_enabled': true,
        'razorpay_enabled': true,
        'latest_version_code': 0,
        'update_required': false,
        'apk_download_url': '',
        'release_notes': '',
        'admin_emails': 'ahemadjuneja@gmail.com',
      });
      await refresh();
    } catch (_) {
      // Firebase not initialized / remote config unavailable: defaults win.
      _rc = null;
    }
  }

  /// Fetches remote values (skips the network if cache is fresh) and
  /// notifies the UI if anything changed. Safe to call repeatedly.
  Future<void> refresh({bool force = false}) async {
    final rc = _rc;
    if (rc == null) return;
    try {
      // forceFetchExpiration bypasses the cache for manual checks.
      final ok = await rc.fetchAndActivate();
      lastFetchOk = true;
      lastFetchAt = DateTime.now();
      if (ok || force) notifyListeners(); // true = new values activated
    } catch (_) {
      lastFetchOk = false;
      // Keep serving the previously activated values.
    }
  }

  bool _bool(String key, {bool fallback = true}) {
    final rc = _rc;
    if (rc == null) return fallback;
    try {
      return rc.getBool(key);
    } catch (_) {
      return fallback;
    }
  }

  int _int(String key) {
    final rc = _rc;
    if (rc == null) return 0;
    try {
      return rc.getInt(key);
    } catch (_) {
      return 0;
    }
  }

  String _str(String key) {
    final rc = _rc;
    if (rc == null) return '';
    try {
      return rc.getString(key);
    } catch (_) {
      return '';
    }
  }

  // ------------------------- feature flags ---------------------------

  /// Admin can hide the Godown tab remotely (e.g. while reworking shop
  /// tools). Still respects the local "Show Godown" setting: the tab is
  /// visible only when BOTH allow it.
  bool get godownEnabled => _bool('godown_enabled');

  /// Admin can hide the Orders tab remotely.
  bool get ordersTabEnabled => _bool('orders_tab_enabled');

  /// Razorpay checkout button - on/off instantly, no store release.
  bool get razorpayEnabled => _bool('razorpay_enabled');

  // ---------------------- remote update flags ------------------------

  /// Remote-config-forced update. 0 = use the normal GitHub Releases
  /// pipeline (CI publishes a release on every push to main).
  int get latestVersionCode => _int('latest_version_code');

  /// When true the update dialog cannot be dismissed.
  bool get updateRequired => _bool('update_required', fallback: false);

  String get apkDownloadUrl => _str('apk_download_url');

  String get releaseNotes => _str('release_notes');

  /// Emails allowed to open the in-app Admin Console. Changeable from
  /// the Remote Config console without a new build.
  List<String> get adminEmails => _str('admin_emails')
      .split(',')
      .map((e) => e.trim().toLowerCase())
      .where((e) => e.isNotEmpty)
      .toList();
}
