import 'dart:async';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_theme.dart';
import '../data/crash_reporter.dart';
import '../data/remote_config_service.dart';
import '../data/sync_service.dart';
import '../data/update_service.dart';
import '../state/auth_provider.dart';
import '../state/cart_provider.dart';
import '../state/catalog_provider.dart';
import '../state/orders_provider.dart';
import '../state/settings_provider.dart';
import '../widgets/error_boundary.dart';
import 'catalog/catalog_screen.dart';
import 'godown/godown_screen.dart';
import 'godown/orders_screen.dart';

/// Root of the signed-in app with bottom tabs: Catalog (order taking),
/// Orders (pack pending orders) and Godown (shop staff tools).
///
/// Tab visibility is controlled by REMOTE FEATURE FLAGS (Firebase Remote
/// Config, changeable from the admin console without a new build) in
/// combination with the local "Show Godown" setting:
///   - Orders tab needs   orders_tab_enabled = true
///   - Godown tab needs   godown_enabled = true AND local setting ON
/// The Godown tab can be hidden so a customer holding the phone cannot
/// tamper with the catalog - flipping it back ON shows it immediately.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  int _tab = 0;
  Timer? _otaTimer;
  bool _wasBackground = false;

  /// Set when this phone is beyond the 2-device limit of the account.
  bool _deviceLimitHit = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _boot());
    // Blinkit/WhatsApp-style OTA: keep checking while the app is open.
    _otaTimer = Timer.periodic(const Duration(minutes: 12), (_) => _otaCheck());
    // Extra retries shortly after launch: phones often connect to the
    // internet a few seconds after the app opens, and a single early
    // check would silently fail then wait 12 minutes - that's why the
    // user had to check manually. These retries close that gap.
    // (Note: one-shot Timer callbacks take NO parameter.)
    Timer(const Duration(seconds: 25), _otaCheck);
    Timer(const Duration(seconds: 90), _otaCheck);
  }

  @override
  void dispose() {
    _otaTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Check for a new version every time the user comes back to the app.
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive) {
      _wasBackground = true;
    } else if (state == AppLifecycleState.resumed && _wasBackground) {
      _wasBackground = false;
      _otaCheck();
    }
  }

  void _otaCheck() {
    if (!mounted) return;
    backgroundUpdateCheck(context);
  }

  Future<void> _boot() async {
    if (!mounted) return;
    final uid = context.read<AuthProvider>().uid;
    if (uid == null) return;

    _reloadAll();
    SyncService.I.attach(uid);
    SyncService.I.onSyncDone = _reloadAll;
    // Fire and forget - device registration (max 2 phones per email).
    _registerDevice(uid);
    await Future.delayed(const Duration(seconds: 3));
    if (!mounted) return;
    // First OTA check of this session (silent pre-download + prompt).
    backgroundUpdateCheck(context);
  }

  void _reloadAll() {
    if (!mounted) return;
    // Each provider reload is isolated: a failure in one feature (e.g.
    // Order History) is reported with its feature tag and cannot take
    // down the others - the UI keeps working.
    CrashReporter.guard('catalog', () => context.read<CatalogProvider>().reload());
    CrashReporter.guard('orders', () => context.read<OrdersProvider>().reload());
    CrashReporter.guard('cart', () => context.read<CartProvider>().reload());
    // Feature flags: keep them fresh alongside data (hourly cache).
    CrashReporter.guard('remote-config', () => RemoteConfigService.I.refresh());
  }

  /// Same vendor email works on at most TWO phones (salesman outside +
  /// boss dispatching from the shop). Each device is listed under
  /// vendors/{uid}/devices. If a third phone tries to use the account it
  /// is blocked with a clear message. Offline start-ups are let through
  /// so daily work never stops; the check repeats once online.
  Future<void> _registerDevice(String uid) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      var deviceId = prefs.getString('device_id');
      if (deviceId == null) {
        deviceId = 'dev_${DateTime.now().millisecondsSinceEpoch}_${Random().nextInt(0x7FFFFFFF)}';
        await prefs.setString('device_id', deviceId);
      }
      final fs = FirebaseFirestore.instance;
      final devices = await fs
          .collection('vendors/$uid/devices')
          .get(const GetOptions(source: Source.server));
      final ids = devices.docs.map((d) => d.id).toSet();
      if (!ids.contains(deviceId)) {
        var maxDevices = 2;
        try {
          final acc = await fs
              .doc('vendors/$uid/account/main')
              .get(const GetOptions(source: Source.server));
          maxDevices = ((acc.data()?['maxDevices'] as num?) ?? 2).toInt();
        } catch (_) {}
        if (ids.length >= maxDevices) {
          if (mounted) setState(() => _deviceLimitHit = true);
          return;
        }
      }
      await fs.doc('vendors/$uid/devices/$deviceId').set(
          {'platform': 'android', 'lastSeen': DateTime.now().millisecondsSinceEpoch},
          SetOptions(merge: true));
    } catch (_) {
      // Offline: allow working locally; checked again on the next sync.
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_deviceLimitHit) {
      return const _DeviceLimitView();
    }
    // Remote feature flags - react instantly when the admin changes them
    // (no app update needed). Combined with the LOCAL settings: the
    // Orders tab needs the local "Show Orders" toggle ON too, and the
    // Godown tab needs the local "Show Godown" toggle ON.
    final rc = context.watch<RemoteConfigService>();
    final showOrders =
        context.watch<SettingsProvider>().showOrders && rc.ordersTabEnabled;
    final showGodown = context.watch<SettingsProvider>().showGodown && rc.godownEnabled;

    // Build the visible tab list from the flags.
    final screens = <Widget>[
      const FeatureBoundary(feature: 'Catalog', child: CatalogScreen()),
      if (showOrders)
        const FeatureBoundary(feature: 'Orders', child: OrdersScreen()),
      if (showGodown)
        const FeatureBoundary(feature: 'Godown', child: GodownScreen()),
    ];
    final destinations = <Widget>[
      const NavigationDestination(
        icon: Icon(Icons.storefront_outlined),
        selectedIcon: Icon(Icons.storefront, color: AppColors.onAccent),
        label: 'Catalog',
      ),
      if (showOrders)
        NavigationDestination(
          icon: _OrdersNavIcon(pending: context.watch<OrdersProvider>().pendingCount, selected: false),
          selectedIcon: _OrdersNavIcon(pending: context.watch<OrdersProvider>().pendingCount, selected: true),
          label: 'Orders',
        ),
      if (showGodown)
        const NavigationDestination(
          icon: Icon(Icons.warehouse_outlined),
          selectedIcon: Icon(Icons.warehouse, color: AppColors.onAccent),
          label: 'Godown',
        ),
    ];

    // A flag can remove the tab we are on - clamp back into range.
    if (_tab >= screens.length) _tab = 0;

    return Scaffold(
      body: IndexedStack(index: _tab, children: screens),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: destinations,
      ),
    );
  }
}

/// Orders tab icon with a small red pending-count badge, so new orders
/// are visible from any tab.
class _OrdersNavIcon extends StatelessWidget {
  final int pending;
  final bool selected;
  const _OrdersNavIcon({required this.pending, required this.selected});

  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Icon(
          selected ? Icons.receipt_long : Icons.receipt_long_outlined,
          color: selected ? AppColors.onAccent : AppColors.textDim,
        ),
        if (pending > 0)
          Positioned(
            top: -6,
            right: -8,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 4.5, vertical: 1.5),
              decoration: BoxDecoration(
                color: AppColors.danger,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: AppColors.surface, width: 1.5),
              ),
              constraints: const BoxConstraints(minWidth: 17, minHeight: 17),
              child: Text(
                '$pending',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w900,
                  color: Colors.black,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Shown when a third phone tries to use the same vendor email.
class _DeviceLimitView extends StatelessWidget {
  const _DeviceLimitView();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.phone_android, size: 72, color: AppColors.danger),
                const SizedBox(height: 22),
                const Text(
                  'Device Limit Reached',
                  style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 12),
                const Text(
                  'This email is already active on 2 phones. Sign out from one of them '
                  '(or remove it from the device list) and try again.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 15.5, color: AppColors.textDim, height: 1.5),
                ),
                const SizedBox(height: 30),
                FilledButton(
                  onPressed: () => context.read<AuthProvider>().signOut(),
                  child: const Text('Sign Out'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
