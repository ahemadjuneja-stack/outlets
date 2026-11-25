import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import '../app_theme.dart';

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

/// In-App OTA update.
///
/// Reads `app_config/version` in Firestore:
///   latestVersionCode, latestVersionName, apkDownloadUrl,
///   forceUpdate, releaseNotes
///
/// If latestVersionCode > installed build number it offers a download;
/// the APK installs on top of the existing app so the local database and
/// private images are never lost.
class UpdateService {
  static Future<AppUpdate?> fetchLatest() async {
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

  static Future<AppUpdate?> hasNewer() async {
    final latest = await fetchLatest();
    if (latest == null) return null;
    final info = await PackageInfo.fromPlatform();
    final installed = int.tryParse(info.buildNumber) ?? 0;
    if (latest.versionCode > installed) return latest;
    return null;
  }
}

Future<void> checkForUpdateAndPrompt(BuildContext context) async {
  final update = await UpdateService.hasNewer();
  if (update == null) return;
  if (!context.mounted) return;
  await showDialog(
    context: context,
    barrierDismissible: !update.forceUpdate,
    builder: (_) => _UpdateDialog(update: update),
  );
}

class _UpdateDialog extends StatefulWidget {
  final AppUpdate update;
  const _UpdateDialog({required this.update});

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  bool _downloading = false;
  double? _progress;
  String? _error;

  Future<void> _downloadAndInstall() async {
    setState(() {
      _downloading = true;
      _error = null;
      _progress = null;
    });
    try {
      final docs = await getApplicationDocumentsDirectory();
      final dir = Directory('${docs.path}/updates');
      if (!await dir.exists()) await dir.create(recursive: true);
      final savePath = '${dir.path}/outlet-${widget.update.versionName}.apk';
      await Dio().download(
        widget.update.apkUrl,
        savePath,
        onReceiveProgress: (received, total) {
          if (total > 0 && mounted) {
            setState(() => _progress = received / total);
          }
        },
      );
      final result = await OpenFilex.open(savePath);
      if (result.type != ResultType.done && mounted) {
        setState(() => _error = result.message);
      }
    } catch (e) {
      if (mounted) setState(() => _error = 'Download failed. Check internet and try again.');
    } finally {
      if (mounted) setState(() => _downloading = false);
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
            if (_downloading) ...[
              const SizedBox(height: 16),
              LinearProgressIndicator(
                value: _progress,
                backgroundColor: AppColors.surface2,
                color: AppColors.accent,
              ),
              const SizedBox(height: 6),
              Text(
                _progress == null ? 'Starting download...' : 'Downloading ${( _progress! * 100).toStringAsFixed(0)}%',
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
          if (!u.forceUpdate && !_downloading)
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Later'),
            ),
          FilledButton(
            onPressed: _downloading ? null : _downloadAndInstall,
            child: Text(_downloading ? 'Downloading...' : 'Download & Install'),
          ),
        ],
      ),
    );
  }
}
