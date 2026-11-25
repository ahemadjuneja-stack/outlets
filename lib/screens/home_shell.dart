import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_theme.dart';
import '../data/sync_service.dart';
import '../data/update_service.dart';
import '../state/auth_provider.dart';
import '../state/cart_provider.dart';
import '../state/catalog_provider.dart';
import '../state/orders_provider.dart';
import 'catalog/catalog_screen.dart';
import 'godown/godown_screen.dart';

/// Root of the signed-in app with exactly two bottom tabs:
/// Catalog (order taking) and Godown (shop staff tools).
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _boot());
  }

  Future<void> _boot() async {
    if (!mounted) return;
    final uid = context.read<AuthProvider>().uid;
    if (uid == null) return;

    _reloadAll();
    SyncService.I.attach(uid);
    SyncService.I.onSyncDone = _reloadAll;
    // Fire and forget - device registration is best-effort.
    _registerDevice(uid);
    await Future.delayed(const Duration(seconds: 3));
    if (!mounted) return;
    await checkForUpdateAndPrompt(context);
  }

  void _reloadAll() {
    if (!mounted) return;
    context.read<CatalogProvider>().reload();
    context.read<OrdersProvider>().reload();
    context.read<CartProvider>().reload();
  }

  /// Same vendor account works on every device (no staff code needed).
  /// Each device is listed under vendors/{uid}/devices for management.
  Future<void> _registerDevice(String uid) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      var deviceId = prefs.getString('device_id');
      if (deviceId == null) {
        deviceId = 'dev_${DateTime.now().millisecondsSinceEpoch}_${Random().nextInt(0x7FFFFFFF)}';
        await prefs.setString('device_id', deviceId);
      }
      final now = DateTime.now().millisecondsSinceEpoch;
      await FirebaseFirestore.instance
          .doc('vendors/$uid/devices/$deviceId')
          .set({'platform': 'android', 'lastSeen': now}, SetOptions(merge: true));
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _tab,
        children: const [CatalogScreen(), GodownScreen()],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.storefront_outlined),
            selectedIcon: Icon(Icons.storefront, color: AppColors.onAccent),
            label: 'Catalog',
          ),
          NavigationDestination(
            icon: Icon(Icons.warehouse_outlined),
            selectedIcon: Icon(Icons.warehouse, color: AppColors.onAccent),
            label: 'Godown',
          ),
        ],
      ),
    );
  }
}
