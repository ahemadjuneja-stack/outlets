import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'app_theme.dart';
import 'data/crash_reporter.dart';
import 'data/remote_config_service.dart';
import 'screens/catalog/cart_screen.dart';
import 'screens/home_shell.dart';
import 'screens/login_screen.dart';
import 'screens/subscription_gate.dart';
import 'state/auth_provider.dart';
import 'state/cart_provider.dart';
import 'state/catalog_provider.dart';
import 'state/orders_provider.dart';
import 'state/settings_provider.dart';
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
    return Consumer<AuthProvider>(
      builder: (context, auth, _) {
        if (auth.restoring) return const SplashScreen();
        if (!auth.loggedIn) return const LoginScreen();
        return SubscriptionGate(child: const HomeShell());
      },
    );
  }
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
            Container(
              width: 96,
              height: 96,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: AppColors.accent, width: 5),
              ),
              alignment: Alignment.center,
              child: const Text(
                'O',
                style: TextStyle(
                  fontSize: 44,
                  fontWeight: FontWeight.w900,
                  color: AppColors.accent,
                ),
              ),
            ),
            const SizedBox(height: 22),
            const Text(
              'OUTLET',
              style: TextStyle(
                fontSize: 30,
                fontWeight: FontWeight.w900,
                letterSpacing: 4,
                color: AppColors.text,
              ),
            ),
            const SizedBox(height: 30),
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
