import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_theme.dart';
import '../data/crash_reporter.dart';
import '../data/device_session.dart';
import '../data/pin_service.dart';
import '../data/remote_config_service.dart';
import '../data/sync_service.dart';
import '../data/update_service.dart';
import '../state/auth_provider.dart';
import '../state/cart_provider.dart';
import '../state/catalog_provider.dart';
import '../state/inbound_provider.dart';
import '../state/orders_provider.dart';
import '../state/settings_provider.dart';
import '../widgets/error_boundary.dart';
import '../widgets/pin_gate.dart';
import 'catalog/catalog_screen.dart';
import 'godown/godown_screen.dart';
import 'godown/orders_screen.dart';
import 'incoming_orders_screen.dart';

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

  /// Set when both device slots are busy with RUNNING apps.
  bool _deviceLimitHit = false;

  /// Last applied sync revision. A sync tick that changed nothing must
  /// NOT re-read every product photo from SQLite.
  int _lastRevision = -1;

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
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      // Leaving the app re-arms the PIN: when the vendor comes back,
      // Settings / Godown / Orders ask for it again. (Every mounted
      // PinGate locks itself too - this covers the case where the vendor
      // is on an unprotected tab while backgrounding.)
      PinService.I.lock();
      _wasBackground = true;
    } else if (state == AppLifecycleState.inactive) {
      _wasBackground = true;
    } else if (state == AppLifecycleState.resumed && _wasBackground) {
      _wasBackground = false;
      _otaCheck();
      // Coming back to the app: refresh this phone's session heartbeat
      // so the slot is marked ACTIVE again right away.
      DeviceSession.I.beatNow();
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
    _lastRevision = SyncService.I.dataRevision;
    SyncService.I.attach(uid);
    SyncService.I.onSyncDone = _onSyncDone;
    // Live watch on inbound (customer web) orders - stream based, so
    // new orders appear instantly while the app is open.
    CrashReporter.guardSync(
        'incoming', () => context.read<InboundProvider>().listen(uid));
    // Fire and forget - ACTIVE session registration (a slot only counts
    // while the app is actually running on that phone).
    final ok = await DeviceSession.I.register(uid);
    if (!mounted) return;
    if (!ok) {
      setState(() => _deviceLimitHit = true);
      return;
    }
    if (_deviceLimitHit) setState(() => _deviceLimitHit = false);
    await Future.delayed(const Duration(seconds: 3));
    if (!mounted) return;
    // First OTA check of this session (silent pre-download + prompt).
    backgroundUpdateCheck(context);
  }

  /// Called after every sync run. Reload the UI ONLY if a pull actually
  /// applied a changed document (or the vendor switch reset the data).
  void _onSyncDone() {
    if (!mounted) return;
    if (SyncService.I.dataRevision == _lastRevision) return;
    _lastRevision = SyncService.I.dataRevision;
    _reloadAll();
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

  @override
  Widget build(BuildContext context) {
    if (_deviceLimitHit) {
      return _DeviceLimitView(onRetry: () {
        setState(() => _deviceLimitHit = false);
        _boot();
      });
    }
    // Remote feature flags - react instantly when the admin changes them
    // (no app update needed). Combined with the LOCAL settings: the
    // Orders tab needs the local "Show Orders" toggle ON too, and the
    // Godown tab needs the local "Show Godown" toggle ON.
    final rc = context.watch<RemoteConfigService>();
    final showOrders =
        context.watch<SettingsProvider>().showOrders && rc.ordersTabEnabled;
    final showGodown = context.watch<SettingsProvider>().showGodown && rc.godownEnabled;
    final inbound = context.watch<InboundProvider>();

    // Build the visible tab list from the flags.
    final screens = <Widget>[
      const FeatureBoundary(feature: 'Catalog', child: CatalogScreen()),
      if (showOrders)
        const FeatureBoundary(
          feature: 'Incoming',
          child: PinGate(title: 'Incoming', child: IncomingOrdersScreen()),
        ),
      if (showOrders)
        const FeatureBoundary(
          feature: 'Orders',
          child: PinGate(title: 'Orders', child: OrdersScreen()),
        ),
      if (showGodown)
        const FeatureBoundary(
          feature: 'Godown',
          child: PinGate(title: 'Godown', child: GodownScreen()),
        ),
    ];
    final destinations = <Widget>[
      const NavigationDestination(
        icon: Icon(Icons.storefront_outlined),
        selectedIcon: Icon(Icons.storefront, color: AppColors.onAccent),
        label: 'Catalog',
      ),
      if (showOrders)
        NavigationDestination(
          icon: _BadgeNavIcon(
              icon: Icons.move_to_inbox_outlined,
              selectedIcon: Icons.move_to_inbox,
              count: inbound.newCount),
          selectedIcon: _BadgeNavIcon(
              icon: Icons.move_to_inbox_outlined,
              selectedIcon: Icons.move_to_inbox,
              count: inbound.newCount,
              selected: true),
          label: 'Incoming',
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

/// Any tab icon with a small red count badge (shared by Incoming and
/// Orders so new items are visible from any tab).
class _BadgeNavIcon extends StatelessWidget {
  final IconData icon;
  final IconData selectedIcon;
  final int count;
  final bool selected;
  const _BadgeNavIcon({
    required this.icon,
    required this.selectedIcon,
    required this.count,
    this.selected = false,
  });

  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Icon(
          selected ? selectedIcon : icon,
          color: selected ? AppColors.onAccent : AppColors.textDim,
        ),
        if (count > 0)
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
                '$count',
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

/// Shown when both login slots are busy with RUNNING apps. A phone whose
/// app is CLOSED frees its slot automatically after ~10 minutes, and
/// signing out frees it instantly.
class _DeviceLimitView extends StatelessWidget {
  final VoidCallback onRetry;
  const _DeviceLimitView({required this.onRetry});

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
                  'This email is already OPEN on 2 phones right now.\n'
                  'Close the app on one of them (or sign out there) - its '
                  'slot frees automatically after a few minutes.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 15.5, color: AppColors.textDim, height: 1.5),
                ),
                const SizedBox(height: 30),
                FilledButton(
                  onPressed: onRetry,
                  child: const Text('Try Again'),
                ),
                const SizedBox(height: 12),
                OutlinedButton(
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
