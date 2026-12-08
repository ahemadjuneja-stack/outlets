import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_theme.dart';
import '../config/build_config.dart';
import '../widgets/common.dart';
import 'crash_reporter.dart';
import 'local_db.dart';
import 'remote_config_service.dart';
import 'sync_service.dart';

class AppUpdate {
  final int versionCode;
  final String versionName;
  final String apkUrl;
  final bool forceUpdate;
  final String releaseNotes;

  AppUpdate({
    required this.versionCode,
    required this.versionName,
    required this.apkUrl,
    required this.forceUpdate,
    required this.releaseNotes,
  });
}

/// In-App OTA update - fully automatic, no manual step anywhere.
///
/// Pipeline: `git push` -> GitHub Actions builds the APK -> GitHub Release
/// on THIS (public) repo -> this service checks the repo's public
/// Releases API and the app updates itself in place (data, orders and
/// photos are never touched).
///
/// Sources (in order):
///   1. GitHub Releases API of the PUBLIC source repo. The old
///      `outlet-updates` mirror repo was deleted; the source repo
///      itself is public now, so the app (which has no token) can read
///      its releases directly - one less moving part, no mirror to
///      break.
///      https://api.github.com/repos/ahemadjuneja-stack/outlets/releases/latest
///   2. Firestore `app_config/version` (manual fallback)
///
/// Checks happen automatically: on app open (even before login), after
/// login, every ~12 minutes while the app is open, and every time the
/// app comes back from the background. The APK is pre-downloaded
/// quietly in the background. The prompt is skippable with "Later"
/// unless the admin forced the update, and it never opens while a cart
/// has items in it (a vendor mid-order is never interrupted).
class UpdateService {
  /// PUBLIC source repo - releases are readable without any token. The
  /// old mirror repo (`outlet-updates`) was deleted, which silently
  /// killed every update check (404) - this is the direct fix.
  static const String _ghLatest =
      'https://api.github.com/repos/ahemadjuneja-stack/outlets/releases/latest';

  /// Guards so we never stack two update gates / two downloads.
  static bool _busy = false;
  static bool gateVisible = false;

  /// ETag cache: 304 responses cost nothing against GitHub's rate limit,
  // so the frequent automatic checks are essentially free.
  static const String _kEtag = 'ota_github_etag_v2';

  /// ETag from the last 200 response, HELD IN MEMORY ONLY. It is written
  /// to SharedPreferences (commitPendingEtag) ONLY after the vendor has
  /// actually seen the prompt (gate opened) - never before. Saving it
  /// right after the fetch used to hide updates: if the prompt was then
  /// skipped (open cart, dead context, ...) the next check answered 304
  /// "nothing changed" and the update was never shown to anyone.
  static String? _pendingEtag;

  /// A fresh check starts clean: an ETag held from an older (failed or
  /// superseded) check must never be committed later by accident.
  static void beginEtagCheck() => _pendingEtag = null;

  /// Called when a 200 response carries a new ETag. Only HOLDS it - see
  /// commitPendingEtag for the moment it is allowed to be saved.
  static void holdEtag(String? etag) {
    if (etag != null && etag.isNotEmpty) _pendingEtag = etag;
  }

  /// Saves the held ETag - the ONLY path that writes it. Callers must
  /// call this ONLY once the update was acted on: the prompt is on
  /// screen (_openGate) or there was nothing to show at all (no newer
  /// build / no update). A skipped prompt deliberately does NOT commit,
  /// so the next check refetches the full body and the prompt appears.
  static Future<void> commitPendingEtag() async {
    final e = _pendingEtag;
    if (e == null || e.isEmpty) return;
    try {
      await (await SharedPreferences.getInstance()).setString(_kEtag, e);
    } catch (_) {}
  }

  /// Version the vendor chose to skip with "Later". It is remembered so
  /// an automatic resume does not immediately show the same prompt again.
  static const String laterVersionKey = 'ota_later_version';

  static String _apkPath(String docsPath, AppUpdate u) =>
      '$docsPath/updates/outlet-${u.versionCode}.apk';

  static Future<AppUpdate?> fetchLatest({bool forceRefresh = false}) async {
    // Play Store builds NEVER self-update: the flavor has no
    // REQUEST_INSTALL_PACKAGES permission, and checking GitHub would only
    // offer an APK the app cannot install. Updates come from the Play Store.
    if (!BuildConfig.otaEnabled) return null;

    // 0) Remote Config override - the ADMIN can force an emergency
    //    update instantly from the Firebase console (latestVersionCode +
    //    apkDownloadUrl + updateRequired) without waiting for a CI
    //    release. NOTE: this must NOT short-circuit the GitHub check
    //    below. The old early `return` meant that once any stale
    //    latest_version_code was left in Remote Config, /releases/latest
    //    was never read again and every newer GitHub release was
    //    invisible - the OTA silently died for everyone. Remote Config
    //    is now only a CANDIDATE and wins only when strictly newer
    //    (see pickUpdate).
    AppUpdate? rcUpdate;
    try {
      final rc = RemoteConfigService.I;
      if (forceRefresh) {
        await rc.refresh(force: true);
      }
      final code = rc.latestVersionCode;
      final url = rc.apkDownloadUrl;
      if (code > 0 && url.isNotEmpty) {
        rcUpdate = AppUpdate(
          versionCode: code,
          versionName: 'v$code',
          apkUrl: url,
          forceUpdate: rc.updateRequired,
          releaseNotes: rc.releaseNotes,
        );
      }
    } catch (_) {}

    // 1) GitHub Releases - the automatic path (a version tag push
    //    creates a release, so this is always current).
    AppUpdate? ghUpdate;
    try {
      beginEtagCheck(); // held ETag from an older check is stale now
      String? etag;
      if (!forceRefresh) {
        try {
          etag = (await SharedPreferences.getInstance()).getString(_kEtag);
        } catch (_) {}
      }
      final r = await Dio().get(
        _ghLatest,
        options: Options(
          headers: {
            'Accept': 'application/vnd.github+json',
            if (etag != null) 'If-None-Match': etag,
          },
          validateStatus: (s) => s == 200 || s == 304,
          receiveTimeout: const Duration(seconds: 20),
        ),
      );
      if (r.statusCode == 304) {
        ghUpdate = null; // nothing changed since the last full check
      } else if (r.statusCode == 200 && r.data is Map) {
        // HOLD, not save: committing before the prompt was actually
        // shown is what silently hid updates (304 forever after).
        holdEtag(r.headers.value('etag'));
        ghUpdate = parseGitHubRelease(r.data as Map);
      }
    } catch (_) {}

    final best = pickUpdate(rcUpdate, ghUpdate);
    if (best != null) return best;

    // 2) Firestore fallback (manual config, kept for compatibility).
    //    Only reached when BOTH Remote Config and GitHub produced
    //    nothing (e.g. GitHub API rate-limit while offline defaults).
    try {
      final snap = await FirebaseFirestore.instance
          .doc('app_config/version')
          .get(const GetOptions(source: Source.server));
      if (!snap.exists) return null;
      final d = snap.data()!;
      final code = ((d['latestVersionCode'] as num?) ?? 0).toInt();
      final url = (d['apkDownloadUrl'] ?? '').toString();
      if (code <= 0 || url.isEmpty) return null;
      return AppUpdate(
        versionCode: code,
        versionName: (d['latestVersionName'] ?? '').toString(),
        apkUrl: url,
        forceUpdate: d['forceUpdate'] == true,
        releaseNotes: (d['releaseNotes'] ?? '').toString(),
      );
    } catch (_) {
      return null;
    }
  }

  /// Which candidate wins: the GitHub release or the admin's Remote
  /// Config override. Remote Config only wins when STRICTLY newer -
  /// a stale Remote Config value must never hide a newer GitHub
  /// release (that early return used to kill the OTA for everyone
  /// until the flag was manually cleared).
  @visibleForTesting
  static AppUpdate? pickUpdate(AppUpdate? rc, AppUpdate? gh) {
    if (rc != null && (gh == null || rc.versionCode > gh.versionCode)) {
      return rc;
    }
    return gh;
  }

  /// Parses the GitHub `/releases/latest` JSON into an [AppUpdate].
  ///
  /// Tag format: `v<version>-build<number>` (CI REFUSES a tag whose
  /// `build<N>` does not match the pubspec build number, so the parse
  /// can trust it). APK assets are uploaded by CI as
  /// `outlet-v<build>-arm64.apk` (~20 MB, preferred) and
  /// `outlet-v<build>-full.apk` (universal fallback); any other asset
  /// is ignored. Returns null when the release carries no usable
  /// build number or no APK at all (never an exception).
  @visibleForTesting
  static AppUpdate? parseGitHubRelease(Map d) {
    final tag = (d['tag_name'] ?? '').toString();
    final build =
        int.tryParse(RegExp(r'build(\d+)').firstMatch(tag)?.group(1) ?? '');
    // `is List` (not `as List?`): a malformed payload must produce a
    // null result, never a cast exception.
    final assets = d['assets'] is List ? d['assets'] as List : const [];
    String apk = '';
    String apkArm64 = '';
    for (final a in assets) {
      final name = (a['name'] ?? '').toString();
      if (!name.endsWith('.apk')) continue;
      final url = (a['browser_download_url'] ?? '').toString();
      if (url.isEmpty) continue;
      // CI ships a small arm64 build (~3x smaller) plus a universal
      // fallback. Prefer arm64 - virtually every phone is arm64 and the
      // smaller file survives slow / flaky networks far better.
      if (name.contains('arm64')) {
        apkArm64 = url;
      } else if (apk.isEmpty) {
        apk = url;
      }
    }
    if (apkArm64.isNotEmpty) apk = apkArm64;
    if (build == null || build <= 0 || apk.isEmpty) return null;
    var notes = (d['body'] ?? '').toString();
    final cut = notes.indexOf('OTA note:');
    if (cut >= 0) notes = notes.substring(0, cut).trim();
    return AppUpdate(
      versionCode: build,
      versionName: (d['name'] ?? tag).toString(),
      apkUrl: apk,
      forceUpdate: false,
      releaseNotes: notes,
    );
  }

  static Future<AppUpdate?> hasNewer({bool forceRefresh = false}) async {
    final latest = await fetchLatest(forceRefresh: forceRefresh);
    if (latest == null) return null;
    final info = await PackageInfo.fromPlatform();
    final installed = int.tryParse(info.buildNumber) ?? 0;
    // Only a STRICTLY higher build number counts as an update, so the
    // prompt can never loop on the version that is already installed.
    if (latest.versionCode > installed) return latest;
    return null;
  }

  /// Silently downloads the APK into the app documents folder.
  /// Returns the local path on success (null on any failure - the gate
  /// will then offer a normal download instead).
  static Future<String?> preDownload(AppUpdate u) async {
    try {
      final docs = await getApplicationDocumentsDirectory();
      final dir = Directory('${docs.path}/updates');
      if (!await dir.exists()) await dir.create(recursive: true);
      final savePath = _apkPath(docs.path, u);
      final f = File(savePath);
      if (await f.exists() && await f.length() > 1000) return savePath;
      // Clean older APKs so storage never piles up.
      final old = dir.listSync().whereType<File>().toList();
      // Download to a .part file first and only rename on success, so an
      // interrupted download can never leave a broken half-APK cached
      // (a cached partial file used to make every later install fail).
      final partPath = '$savePath.part';
      final part = File(partPath);
      if (await part.exists()) {
        try {
          await part.delete();
        } catch (_) {}
      }
      await Dio().download(u.apkUrl, partPath);
      await part.rename(savePath);
      for (final o in old) {
        if (o.path != savePath && o.path != partPath) {
          try {
            await o.delete();
          } catch (_) {}
        }
      }
      return savePath;
    } catch (_) {
      return null;
    }
  }

  /// Whether the APK for this update has already been pre-downloaded.
  static Future<bool> isReadyOffline(AppUpdate u) async {
    try {
      final docs = await getApplicationDocumentsDirectory();
      final f = File(_apkPath(docs.path, u));
      return await f.exists() && await f.length() > 1000;
    } catch (_) {
      return false;
    }
  }
}

/// Automatic (background) check: looks for a newer build, silently
/// pre-downloads the APK, then shows the update prompt - skippable with
/// "Later" unless forceUpdate is set, and never while a cart has items.
/// Called on app open, after login, periodically and on app resume -
/// safe to call repeatedly, it never stacks gates.
///
/// [manual] is the user-initiated "Check for Updates" path and behaves
/// differently on purpose: a remembered "Later" is ignored (the user
/// explicitly asked), the open-cart guard is skipped (the vendor is in
/// control, and the prompt stays skippable) and "nothing new" is
/// ANSWERED with a snackbar instead of silence - a silent manual
/// button looks exactly like a broken one.
Future<void> backgroundUpdateCheck(BuildContext context,
    {bool forceRefresh = false, bool manual = false}) async {
  if (!BuildConfig.otaEnabled) return;
  if (UpdateService._busy || UpdateService.gateVisible) return;
  UpdateService._busy = true;
  try {
    final update = await CrashReporter.guard('ota',
        () async => await UpdateService.hasNewer(forceRefresh: forceRefresh));
    if (update == null) {
      // Nothing newer / no update at all: nothing could be hidden, so
      // the held ETag may be saved - future checks become free 304s.
      await UpdateService.commitPendingEtag();
      if (manual && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('You are on the latest version of OUTLET')),
        );
      }
      return;
    }

    // "Later" means later - do not show the same prompt again on every
    // resume. MANUAL checks ignore this: tapping "Check for Updates"
    // is an explicit request, and silently ignoring it (what the old
    // code did) is indistinguishable from a dead button.
    if (!manual && !update.forceUpdate) {
      try {
        final prefs = await SharedPreferences.getInstance();
        if ((prefs.getInt(UpdateService.laterVersionKey) ?? 0) ==
            update.versionCode) {
          // The vendor already SAW and skipped this exact version - the
          // ETag may be saved (this is not a hidden update).
          await UpdateService.commitPendingEtag();
          return;
        }
      } catch (_) {}
    }

    await UpdateService.preDownload(update); // silent, ignore failures
    if (!context.mounted) return; // no commit: the prompt still owes a showing

    // Never interrupt an open cart on an AUTOMATIC check - a vendor
    // placing an order must not be pushed into the Android installer
    // mid-checkout. A MANUAL check is the vendor's own request, so the
    // prompt still shows (and stays skippable with "Later").
    // NO ETag commit in either case: the update must still show once
    // the cart is empty.
    if (!manual) {
      try {
        if ((await LocalDb.I.cartItems()).isNotEmpty) return;
      } catch (_) {}
    }

    _openGate(context, update);
  } finally {
    UpdateService._busy = false;
  }
}

void _openGate(BuildContext context, AppUpdate update) {
  // The prompt is now VISIBLE to the vendor - this is the first moment
  // the ETag may be saved. Committing any earlier (right after the
  // fetch) used to hide updates behind an eternal 304 whenever the
  // prompt got skipped here (open cart / dead context).
  UpdateService.commitPendingEtag();
  UpdateService.gateVisible = true;
  Navigator.of(context, rootNavigator: true)
      .push(MaterialPageRoute(
    fullscreenDialog: true,
    builder: (_) => UpdateGateScreen(update: update),
  ))
      .whenComplete(() => UpdateService.gateVisible = false);
}

/// Manual check from Settings (and the Godown menu) - bypasses the
/// ETag cache so it always talks to GitHub fresh, ignores a remembered
/// "Later" and always answers the user: the update prompt, or a clear
/// "you are on the latest version" snackbar.
Future<void> checkForUpdateAndPrompt(BuildContext context) =>
    backgroundUpdateCheck(context, forceRefresh: true, manual: true);

/// Full-screen update prompt. "Later" is available unless the admin set
/// forceUpdate; the APK is pre-downloaded in the background so the
/// Update tap usually goes straight to the Android installer.
class UpdateGateScreen extends StatefulWidget {
  final AppUpdate update;
  const UpdateGateScreen({super.key, required this.update});

  @override
  State<UpdateGateScreen> createState() => _UpdateGateScreenState();
}

class _UpdateGateScreenState extends State<UpdateGateScreen> {
  bool _busy = false;
  double? _progress;
  String? _error;
  bool _preDownloaded = false;

  @override
  void initState() {
    super.initState();
    UpdateService.isReadyOffline(widget.update).then((v) {
      if (mounted) setState(() => _preDownloaded = v);
    });
  }

  Future<void> _update() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      if (_preDownloaded) _progress = 1.0;
    });
    try {
      final docs = await getApplicationDocumentsDirectory();
      final dir = Directory('${docs.path}/updates');
      if (!await dir.exists()) await dir.create(recursive: true);
      final savePath = '${dir.path}/outlet-${widget.update.versionCode}.apk';
      if (!_preDownloaded) {
        // Atomic download (.part -> rename): a half-downloaded APK must
        // never be handed to the Android package installer.
        final partPath = '$savePath.part';
        final part = File(partPath);
        if (await part.exists()) {
          try {
            await part.delete();
          } catch (_) {}
        }
        await Dio().download(
          widget.update.apkUrl,
          partPath,
          onReceiveProgress: (received, total) {
            if (total > 0 && mounted) {
              setState(() => _progress = received / total);
            }
          },
        );
        await part.rename(savePath);
      }
      final result = await OpenFilex.open(savePath);
      if (result.type != ResultType.done && mounted) {
        setState(() => _error =
            "Android refused to open the installer. Tap Update again - or if it still fails, uninstall OUTLET once and install this update. Check the sync count below first: unsynced items live only on this phone.");
      } else if (mounted) {
        // Installer opened - the user is now in the Android installer
        // flow. Keep the gate up: if they cancel, they land right back
        // here with the Update button ready to tap again.
        setState(() => _preDownloaded = true);
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error =
            'Download failed. Check internet and tap Update again.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Remembers the skipped version so an automatic resume check does not
  /// immediately re-open the same prompt. Forced updates never call this.
  Future<void> _rememberLater() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(
          UpdateService.laterVersionKey, widget.update.versionCode);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final u = widget.update;
    return PopScope(
      // Skippable unless the admin forced this update.
      canPop: !u.forceUpdate,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _rememberLater();
      },
      child: Scaffold(
        backgroundColor: AppColors.bg,
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 30, vertical: 28),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: 14),
                  const BrandMark(height: 44),
                  const SizedBox(height: 30),
                  Container(
                    alignment: Alignment.center,
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.system_update_alt,
                        size: 50, color: AppColors.accent),
                  ),
                  const SizedBox(height: 26),
                  const Text(
                    'New Update Available',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Version ${u.versionName.isEmpty ? u.versionCode : u.versionName}',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        color: AppColors.accent,
                        fontWeight: FontWeight.w800,
                        fontSize: 17),
                  ),
                  const SizedBox(height: 14),
                  if (u.releaseNotes.isNotEmpty)
                    Text(
                      u.releaseNotes,
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 14.5, height: 1.45, color: AppColors.textDim),
                    ),
                  const SizedBox(height: 14),
                  // Never promise that unsynced data is "safe in the
                  // cloud" - show the real pending count instead.
                  AnimatedBuilder(
                    animation: SyncService.I,
                    builder: (context, _) {
                      final pending = SyncService.I.pendingCount;
                      return Text(
                        pending > 0
                            ? '$pending item${pending == 1 ? '' : 's'} still waiting to sync. Unsynced data is only on this phone.'
                            : 'All changes are synced.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                            color: AppColors.textDim, fontSize: 13.5, height: 1.4),
                      );
                    },
                  ),
                  const SizedBox(height: 28),
                  FilledButton.icon(
                    onPressed: _busy ? null : _update,
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 15),
                    ),
                    icon: _busy
                        ? const SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(
                                color: AppColors.onAccent, strokeWidth: 3),
                          )
                        : const Icon(Icons.download_done_outlined),
                    label: Text(
                      _busy
                          ? (_progress == null
                              ? 'Starting download...'
                              : 'Downloading ${(_progress! * 100).toStringAsFixed(0)}%')
                          : 'Update New Version',
                      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                    ),
                  ),
                  if (!u.forceUpdate) ...[
                    const SizedBox(height: 12),
                    TextButton(
                      onPressed: _busy ? null : () async {
                        await _rememberLater();
                        if (mounted) Navigator.of(context).pop();
                      },
                      child: const Text(
                        'Later',
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                  if (_busy) ...[
                    const SizedBox(height: 14),
                    LinearProgressIndicator(
                      value: _progress,
                      backgroundColor: AppColors.surface2,
                      color: AppColors.accent,
                    ),
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: 14),
                    Text(
                      _error!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: AppColors.danger, fontSize: 14, height: 1.4),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
