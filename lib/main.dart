import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_theme.dart';
import 'data/app_check_service.dart';
import 'data/crash_reporter.dart';
import 'data/pin_service.dart';
import 'data/remote_config_service.dart';
import 'data/update_service.dart';
import 'screens/catalog/cart_screen.dart';
import 'screens/home_shell.dart';
import 'screens/login_screen.dart';
import 'screens/register_screen.dart';
import 'screens/subscription_gate.dart';
import 'screens/verify_email_screen.dart';
import 'state/auth_provider.dart';
import 'state/cart_provider.dart';
import 'state/catalog_provider.dart';
import 'state/inbound_provider.dart';
import 'state/orders_provider.dart';
import 'state/settings_provider.dart';
import 'widgets/common.dart';
import 'widgets/error_boundary.dart';

Future<void> main() async {
  // Everything runs inside a guarded zone: an uncaught async error can
  // never crash or freeze the app - it is reported to Crashlytics and
  // the UI stays responsive.
  await runZonedGuarded(() async {
    WidgetsFlutterBinding.ensureInitialized();

    // Build/layout failures show our dark-blue fallback card instead of
    // the grey screen, and are reported with the failing widget name.
    installErrorWidgetBuilder();

    // Load local settings (e.g. Show Price - OFF by default) before the UI
    // is built so no field flashes on screen. This also warms up the
    // SharedPreferences instance, so the cached-session check below is a
    // synchronous read.
    await SettingsProvider.I.load();
    // PIN gate state (only a boolean + hash are read here).
    await PinService.I.load();
    // Cached session - known BEFORE the first frame, so a returning
    // vendor lands straight in their workspace (offline-first) and only
    // a truly fresh install sees the brand placeholder (once, no
    // spinner). Firebase + auth restore run in the BACKGROUND.
    final prefs = await SharedPreferences.getInstance();
    final cachedUid = prefs.getString('cached_uid');
    runApp(OutletApp(cachedUid: cachedUid));
  }, reportZoneError);
}

class OutletApp extends StatefulWidget {
  final String? cachedUid;

  const OutletApp({super.key, this.cachedUid});

  @override
  State<OutletApp> createState() => _OutletAppState();
}

class _OutletAppState extends State<OutletApp> {
  @override
  void initState() {
    super.initState();
    // Signals AuthProvider.restore() to wait for Firebase - MUST be set
    // before the first provider build, synchronously here.
    AuthProvider.beginFirebaseInit();
    _initFirebase();
  }

  Future<void> _initFirebase() async {
    // Initializes Firebase AND wires Crashlytics error collection
    // (framework errors, zone errors, manual feature-tagged reports).
    final ok = await initCrashReporting();
    // App Check runs in MONITORING mode until enforcement is enabled in
    // the Firebase console. A failure here never blocks the app.
    await AppCheckService.init();
    if (!ok) {
      // Bad / placeholder google-services.json: the app still opens and
      // shows a clear message on the login screen instead of crashing.
      AuthProvider.firebaseInitError = 'Firebase failed to initialize.';
    }
    // Remote Config / feature flags - runs on defaults when offline.
    await CrashReporter.guard('remote-config',
        () => RemoteConfigService.I.init());
    // Unblocks AuthProvider.restore() (it ran long ago - the user has
    // been looking at their workspace the whole time).
    AuthProvider.markFirebaseReady();
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => AuthProvider()..restore()),
        ChangeNotifierProvider(create: (_) => CatalogProvider()),
        ChangeNotifierProvider(create: (_) => CartProvider()),
        ChangeNotifierProvider(create: (_) => OrdersProvider()),
        ChangeNotifierProvider(create: (_) => InboundProvider()),
        ChangeNotifierProvider.value(value: SettingsProvider.I),
        ChangeNotifierProvider.value(value: RemoteConfigService.I),
      ],
      child: MaterialApp(
        title: 'OUTLET',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.dark,
        routes: {
          '/cart': (context) => const CartScreen(),
        },
        home: _root(),
      ),
    );
  }

  /// v2 offline-first startup. There is NO SplashScreen and NO spinner
  /// at app open:
  ///   - A returning vendor (cached session) is rendered straight into
  ///     SubscriptionGate > HomeShell on their LOCAL database while
  ///     Firebase/auth restore complete in the background.
  ///   - A fresh install (no cached session) sees the minimal brand
  ///     placeholder exactly once, then the login screen.
  /// The verify-email / profile gates still apply - they just resolve a
  /// moment later, when restore() finishes.
  Widget _root() {
    return _OTABootstrap(
      child: Consumer<AuthProvider>(
        builder: (context, auth, _) {
          if (auth.restoring) {
            return widget.cachedUid != null
                ? SubscriptionGate(child: const HomeShell())
                : const _FirstLaunchPlaceholder();
          }
          if (!auth.loggedIn) return const LoginScreen();
          // Fake-email lockout for EMAIL/PASSWORD sign-ups only: an
          // account whose email is not verified cannot pass this gate -
          // the verification link only arrives at a real inbox. Google
          // vendors skip this gate entirely (verified by definition).
          if (auth.needsEmailVerification) return const VerifyEmailScreen();
          // Pre-profile email/password vendors collect their business
          // profile BEFORE entering the app. Google vendors skip this
          // gate too and go straight into the workspace.
          if (auth.needsProfileSetup) {
            return const RegisterScreen();
          }
          return SubscriptionGate(child: const HomeShell());
        },
      ),
    );
  }
}

/// Runs the OTA update check the moment the app opens - even before
/// login - so the blocking "Update" gate is the very first thing a user
/// of an outdated build sees. (HomeShell keeps the periodic + on-resume
/// checks running once the vendor is inside the app.)
class _OTABootstrap extends StatefulWidget {
  final Widget child;
  const _OTABootstrap({required this.child});

  @override
  State<_OTABootstrap> createState() => _OTABootstrapState();
}

class _OTABootstrapState extends State<_OTABootstrap> {
  bool _checked = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_checked && mounted) {
        _checked = true;
        backgroundUpdateCheck(context);
      }
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Shown ONLY on a fresh install (no cached session) while the auth
/// state restores in the background - the one-time minimal placeholder.
/// Deliberately NO spinner: the brand appears and the next screen takes
/// over the moment restore() resolves (usually the login screen).
class _FirstLaunchPlaceholder extends StatelessWidget {
  const _FirstLaunchPlaceholder();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Brand cloud - the same artwork as the app icon / native
            // splash, so the launch feels like one continuous motion.
            const AnimatedCloud(height: 118),
            const SizedBox(height: 26),
            const OutletLogo(height: 58),
          ],
        ),
      ),
    );
  }
}
