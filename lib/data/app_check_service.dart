import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'crash_reporter.dart';

/// Firebase App Check activation.
///
/// IMPORTANT - which provider works for a SIDELOADED APK:
/// Play Integrity (the default on Android) requires the app to be
/// installed from Google Play. This app is shipped as a standalone APK,
/// so Play Integrity will NOT attest it. The supported provider for apps
/// outside Google Play is a CUSTOM provider: your own attestation endpoint
/// mints App Check tokens with the Firebase Admin SDK. The Flutter plugin
/// does not expose a custom provider API, so it is wired here through a
/// small native method channel (`app_check_custom/activate`) that your
/// Android project implements with the Firebase App Check Android SDK.
///
/// Build with:
///   --dart-define=APP_CHECK_PROVIDER=custom      (sideloaded release)
///   --dart-define=APP_CHECK_PROVIDER=debug       (testers / local)
///   --dart-define=APP_CHECK_PROVIDER=playIntegrity (Play builds only)
///
/// Enforcement is NEVER switched on from this code. Keep enforcement OFF
/// in the Firebase console first, watch App Check metrics for a few days,
/// register debug-provider tokens for testers, then enable enforcement
/// per service (Firestore first, then Auth / Functions / Storage).
class AppCheckService {
  AppCheckService._();

  static const MethodChannel _custom = MethodChannel('app_check_custom');
  static const String _providerFromEnv = String.fromEnvironment(
    'APP_CHECK_PROVIDER',
    defaultValue: 'playIntegrity',
  );

  static bool _activated = false;

  static Future<void> init() async {
    if (_activated) return;
    _activated = true;
    try {
      if (kDebugMode || _providerFromEnv == 'debug') {
        await FirebaseAppCheck.instance.activate(
          androidProvider: AndroidProvider.debug,
        );
        CrashReporter.log('app check: debug provider');
      } else if (_providerFromEnv == 'custom') {
        // Custom provider is native (see comment above). If the channel
        // is missing, App Check simply stays inactive - enforcement must
        // still be OFF in the console until this succeeds on real phones.
        await _custom.invokeMethod<void>('activate');
        CrashReporter.log('app check: custom provider');
      } else {
        await FirebaseAppCheck.instance.activate(
          androidProvider: AndroidProvider.playIntegrity,
        );
        CrashReporter.log('app check: play integrity provider');
      }
      await FirebaseAppCheck.instance.setTokenAutoRefreshEnabled(true);
    } catch (e, s) {
      // Offline-first: App Check failure must never block app startup or
      // local work. Enforcement off in console => requests still succeed.
      await CrashReporter.record(e, s,
          feature: 'app-check', silent: true);
    }
  }
}
