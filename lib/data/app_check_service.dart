import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:flutter/foundation.dart';

import '../config/build_config.dart';
import 'crash_reporter.dart';

/// Firebase App Check activation.
///
/// Policy (see docs/SECURITY_HARDENING.md):
/// - STORE build (`--dart-define=STORE_BUILD=true`, Play flavor):
///   Play Integrity provider - apps installed from Play attest fine.
/// - Debug builds / testers: debug provider (register each tester device's
///   debug token in Console -> App Check -> Manage debug tokens).
/// - Sideloaded GitHub-flavor release builds: App Check stays INACTIVE.
///
/// Why inactive for sideloaded builds: Play Integrity only attests
/// Play-installed apps. The only provider that could attest a sideloaded
/// APK is a CUSTOM provider, and its implementation does not exist yet:
/// the Dart plugin exposes no custom-provider API, so it would need a
/// Kotlin-side AppCheckProvider/AppCheckProviderFactory plus your own
/// HTTPS attestation endpoint that mints tokens with the Firebase Admin
/// SDK (`appCheck().createToken(...)`). Until that native + backend work
/// is done, sideloaded builds run WITHOUT App Check.
///
/// THEREFORE: **App Check enforcement must stay OFF in the Firebase
/// console.** Switching enforcement on would 403 every request from every
/// sideloaded vendor. Local-first design keeps the app usable offline, but
/// cloud sync would stall for those phones.
class AppCheckService {
  AppCheckService._();

  static const String _providerFromEnv = String.fromEnvironment(
    'APP_CHECK_PROVIDER',
    defaultValue: '',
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
        await FirebaseAppCheck.instance.setTokenAutoRefreshEnabled(true);
        CrashReporter.log('app check: debug provider');
        return;
      }
      if (BuildConfig.storeBuild || _providerFromEnv == 'playIntegrity') {
        await FirebaseAppCheck.instance.activate(
          androidProvider: AndroidProvider.playIntegrity,
        );
        await FirebaseAppCheck.instance.setTokenAutoRefreshEnabled(true);
        CrashReporter.log('app check: play integrity provider');
        return;
      }
      // Sideloaded release (github flavor): no native custom provider
      // exists, so this build runs with App Check inactive. Console
      // enforcement must stay OFF - see docs/SECURITY_HARDENING.md.
      CrashReporter.log(
          'app check: inactive (sideloaded build; keep console enforcement OFF)');
    } catch (e, s) {
      // Offline-first: App Check failure must never block app startup or
      // local work. Enforcement off in console => requests still succeed.
      await CrashReporter.record(e, s,
          feature: 'app-check', silent: true);
    }
  }
}
