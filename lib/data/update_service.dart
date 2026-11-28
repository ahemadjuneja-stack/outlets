import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_theme.dart';
import 'crash_reporter.dart';
import 'remote_config_service.dart';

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
///      `outlet-updates` mirror repo no longer exists; the source repo
///      itself is public now, so the app (which has no token) can read
///      its releases directly - one less moving part, no mirror to
///      break.
///      https://api.github.com/repos/ahemadjuneja-stack/outlets/releases/latest
///   2. Firestore `app_config/version` (manual fallback)
///
/// Checks happen automatically: on app start, every ~12 minutes while the
/// app is open, and every time the app comes back from the background
/// (Blinkit/WhatsApp-style silent delivery). The APK is pre-downloaded
/// quietly in the background, so the user usually just taps Install.
class UpdateService {
  /// PUBLIC source repo - releases are readable without any token. The
  /// old mirror repo (`outlet-updates`) was deleted, which silently
  /// killed every update check (404) - this is the direct fix.
  static const String _ghLatest =
      'https://api.github.com/repos/ahemadjuneja-stack/outlets/releases/latest';

  /// Guards so we never stack two update dialogs / two downloads.
  static bool _busy = false;

  /// ETag cache: 304 responses cost nothing against GitHub's rate limit,
  // so the frequent automatic checks are essentially free.
  static const String _kEtag = 'ota_github_etag_v2';

  static String _apkPath(String docsPath, AppUpdate u) =>
      '$docsPath/updates/outlet-${u.versionCode}.apk';

  static Future<AppUpdate?> fetchLatest({bool forceRefresh = false}) async {
    // 0) Remote Config override - the ADMIN can force an update instantly
    //    from the Firebase console (latestVersionCode + apkDownloadUrl +
    //    updateRequired) without waiting for a CI release.
    try {
      final rc = RemoteConfigService.I;
      if (forceRefresh) {
        await rc.refresh(force: true);
      }
      final code = rc.latestVersionCode;
      final url = rc.apkDownloadUrl;
      if (code > 0 && url.isNotEmpty) {
        return AppUpdate(
          versionCode: code,
          versionName: 'v$code',
          apkUrl: url,
          forceUpdate: rc.updateRequired,
          releaseNotes: rc.releaseNotes,
        );
      }
    } catch (_) {}

    // 1) GitHub Releases - the automatic path (CI creates a release on
    //    every push to main, so this is always current).
    try {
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
      if (r.statusCode == 304) return null; // nothing changed since last check
      if (r.statusCode == 200 && r.data is Map) {
        final newEtag = r.headers.value('etag');
        if (newEtag != null && newEtag.isNotEmpty) {
          try {
            await (await SharedPreferences.getInstance()).setString(_kEtag, newEtag);
          } catch (_) {}
        }
        final d = r.data as Map;
        final tag = (d['tag_name'] ?? '').toString();
        final build =
            int.tryParse(RegExp(r'build(\d+)').firstMatch(tag)?.group(1) ?? '');
        final assets = (d['assets'] as List?) ?? const [];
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
        if (build != null && build > 0 && apk.isNotEmpty) {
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
      }
    } catch (_) {}

    // 2) Firestore fallback (manual config, kept for compatibility).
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
  /// Returns the local path on success (null on any failure - the dialog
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
/// pre-downloads the APK, then shows a ready-to-install prompt.
/// Called on app start, periodically and on app resume - safe to call
/// repeatedly, it never stacks dialogs.
Future<void> backgroundUpdateCheck(BuildContext context, {bool forceRefresh = false}) async {
  if (UpdateService._busy) return;
  UpdateService._busy = true;
  try {
    final update = await CrashReporter.guard('ota',
        () async => await UpdateService.hasNewer(forceRefresh: forceRefresh));
    if (update == null) return;
    await UpdateService.preDownload(update); // silent, ignore failures
    if (!context.mounted) return;
    await showDialog(
      context: context,
      barrierDismissible: !update.forceUpdate,
      builder: (_) => _UpdateDialog(update: update),
    );
  } finally {
    UpdateService._busy = false;
  }
}

/// Manual check from the Godown menu - bypasses the ETag cache so it
/// always talks to GitHub fresh.
Future<void> checkForUpdateAndPrompt(BuildContext context) =>
    backgroundUpdateCheck(context, forceRefresh: true);

class _UpdateDialog extends StatefulWidget {
  final AppUpdate update;
  const _UpdateDialog({required this.update});

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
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

  Future<void> _downloadAndInstall() async {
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
            "${result.message}\n\nIf Android says the app can't be installed, uninstall the old OUTLET once and install this update - after that, every future update installs directly over the app (login and data stay safe).");
      }
    } catch (e) {
      if (mounted) setState(() => _error = 'Download failed. Check internet and try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final u = widget.update;
    return PopScope(
      canPop: !u.forceUpdate,
      child: AlertDialog(
        title: Text(u.forceUpdate ? 'Update Required' : 'New Update Available'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Version ${u.versionName.isEmpty ? u.versionCode : u.versionName}',
              style: const TextStyle(color: AppColors.accent, fontWeight: FontWeight.w800, fontSize: 17),
            ),
            const SizedBox(height: 10),
            if (u.releaseNotes.isNotEmpty)
              Text(u.releaseNotes, style: const TextStyle(fontSize: 15, height: 1.4)),
            const SizedBox(height: 10),
            const Text(
              'Your data, orders and photos stay safe - no uninstall needed.',
              style: TextStyle(color: AppColors.textDim, fontSize: 13.5),
            ),
            if (_busy) ...[
              const SizedBox(height: 16),
              LinearProgressIndicator(
                value: _progress,
                backgroundColor: AppColors.surface2,
                color: AppColors.accent,
              ),
              const SizedBox(height: 6),
              Text(
                _progress == null
                    ? 'Starting download...'
                    : 'Downloading ${(_progress! * 100).toStringAsFixed(0)}%',
                style: const TextStyle(fontSize: 13.5, color: AppColors.textDim),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: const TextStyle(color: AppColors.danger, fontSize: 14)),
            ],
          ],
        ),
        actions: [
          if (!u.forceUpdate && !_busy)
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Later'),
            ),
          FilledButton(
            onPressed: _busy ? null : _downloadAndInstall,
            child: Text(_busy
                ? 'Downloading...'
                : _preDownloaded
                    ? 'Install Now'
                    : 'Download & Install'),
          ),
        ],
      ),
    );
  }
}
