import 'dart:io';

import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

/// Automated crash + error reporting (Firebase Crashlytics).
///
/// Every bug is captured with the full stack trace, the device model and
/// Android version (Crashlytics adds those automatically) PLUS the feature
/// tag passed to [record] (e.g. feature: 'Cart'), so the admin console
/// shows exactly WHICH feature and which line of Dart code failed.
///
/// All calls are fully crash-safe: if Firebase/Crashlytics is not
/// initialized (offline first launch, broken google-services.json) the
/// error is only printed to the local log and never rethrown.
class CrashReporter {
  CrashReporter._();

  static bool _enabled = false;

  /// Wires Flutter + platform error streams into Crashlytics. Call once
  /// right after Firebase.initializeApp() succeeds.
  static void init() {
    // Zone errors (async/await failures outside build).
    PlatformDispatcher.instance.onError = (error, stack) {
      record(error, stack, feature: 'uncaught-async');
      return true; // handled: the app keeps running.
    };

    // Framework errors (build/layout failures).
    FlutterError.onError = (details) {
      record(details.exception, details.stack ?? StackTrace.empty,
          feature: _featureFrom(details), silent: details.silent);
    };

    _enabled = true;
  }

  /// Best-effort feature name from a FlutterErrorDetails context.
  static String _featureFrom(FlutterErrorDetails details) {
    try {
      final ctx = details.context?.toString() ?? '';
      final lib = details.library ?? '';
      final summary = details.summary.toString();
      // e.g. "building CartScreen" -> "CartScreen"; keeps the admin
      // console readable: "feature: CartScreen".
      final m = RegExp(r'building (\w+)').firstMatch('$ctx $summary');
      return m?.group(1) ?? (lib.isEmpty ? 'flutter' : lib);
    } catch (_) {
      return 'flutter';
    }
  }

  /// Records an error tagged with the feature it belongs to. Never throws.
  static Future<void> record(
    Object error,
    StackTrace? stack, {
    String feature = 'app',
    bool silent = false,
  }) async {
    if (kDebugMode) {
      debugPrint('[$feature] $error\n$stack');
    }
    try {
      final cr = FirebaseCrashlytics.instance;
      await cr.setCustomKey('feature', feature);
      await cr.recordError(error, stack ?? StackTrace.empty, fatal: !silent);
    } catch (_) {
      // Crashlytics unavailable (Firebase init failed): report locally only
      // so the app NEVER crashes because of the reporter itself.
    }
  }

  /// Logs a non-error breadcrumb (e.g. "OTA download started") to the
  /// Crashlytics log, attached to the NEXT crash report for context.
  static void log(String message) {
    try {
      FirebaseCrashlytics.instance.log(message);
    } catch (_) {}
  }

  // ---------------------- isolation helpers --------------------------

  /// Runs an async feature action; ANY failure is contained: it is
  /// reported with the feature tag and returned as null (or [fallback])
  /// instead of crashing or freezing the whole app.
  static Future<T?> guard<T>(
    String feature,
    Future<T> Function() action, {
    T? fallback,
  }) async {
    try {
      return await action();
    } catch (e, s) {
      await record(e, s, feature: feature);
      return fallback;
    }
  }

  /// Sync version of [guard] for short operations (parse, decode...).
  static T? guardSync<T>(String feature, T Function() action, {T? fallback}) {
    try {
      return action();
    } catch (e, s) {
      record(e, s, feature: feature);
      return fallback;
    }
  }
}

/// Startup bootstrap: initializes Firebase, then Crashlytics. Returns true
/// when Firebase is ready (the app continues offline on false).
Future<bool> initCrashReporting() async {
  try {
    await Firebase.initializeApp();
  } catch (e) {
    // Bad / placeholder google-services.json: keep the app alive; the
    // login screen will explain the problem.
    CrashReporter._enabled = false;
    return false;
  }
  try {
    await FirebaseCrashlytics.instance
        .setCrashlyticsCollectionEnabled(kReleaseMode || kProfileMode);
    CrashReporter.init();
    CrashReporter.log('app started, platform=${Platform.operatingSystem}');
  } catch (_) {
    // Crashlytics failed to activate: plain run without reporting.
  }
  return true;
}
