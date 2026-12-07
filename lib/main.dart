import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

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
    // is built so no field flashes on screen.
    await SettingsProvider.I.load();
    // PIN gate state (only a boolean + hash are read here).
    await PinService.I.load();
    runApp(const OutletApp());
  }, reportZoneError);
}

class OutletApp extends StatefulWidget {
  const OutletApp({super.key});

  @override
  State<OutletApp> createState() => _OutletAppState();
}

class _OutletAppState extends State<OutletApp> {
  bool _firebaseReady = false;

  @override
  void initState() {
    super.initState();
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
    if (mounted) setState(() => _firebaseReady = true);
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

  Widget _root() {
    if (!_firebaseReady) return const SplashScreen();
    return _OTABootstrap(
      child: Consumer<AuthProvider>(
        builder: (context, auth, _) {
          if (auth.restoring) return const SplashScreen();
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

class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key});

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
            const SizedBox(height: 44),
            const SizedBox(
              width: 26,
              height: 26,
              child: CircularProgressIndicator(color: AppColors.accent, strokeWidth: 3),
            ),
          ],
        ),
      ),
    );
  }
}
