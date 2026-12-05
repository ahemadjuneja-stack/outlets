import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../app_theme.dart';
import '../data/remote_config_service.dart';
import '../widgets/common.dart';

/// Admin Console - user management inside the same app, same brand look.
///
/// Access: the signed-in email must be listed in the Remote Config key
/// `admin_emails` (comma-separated; changeable from the Firebase console
/// without a new build). Entry point: Settings -> Admin Console.
///
/// What you can do per vendor:
///   - see email, plan, expiry, active/blocked state
///   - activate / block the account (blocked accounts see the renewal
///     screen on their next subscription check)
///   - extend the subscription by 30 days
///   - change the device limit (1-5 phones)
///   - see every registered phone with ONLINE / OFFLINE status
///   - remove a phone (frees a login slot instantly)
///   - sign the vendor out of ALL phones
class AdminScreen extends StatefulWidget {
  const AdminScreen({super.key});

  /// True when [email] may open the Admin Console.
  static bool isAdminFor(RemoteConfigService rc, String? email) {
    if (email == null || email.isEmpty) return false;
    return rc.adminEmails.contains(email.trim().toLowerCase());
  }

  @override
  State<AdminScreen> createState() => _AdminScreenState();
}

class _AdminScreenState extends State<AdminScreen> {
  List<_Vendor> _vendors = [];
  bool _loading = true;
  String? _error;
  final _search = TextEditingController();
  String _query = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      // All vendor account docs live at vendors/{uid}/account/main.
      final snap = await FirebaseFirestore.instance
          .collectionGroup('account')
          .get(const GetOptions(source: Source.server));
      final vendors = <_Vendor>[];
      for (final d in snap.docs) {
        final uid = d.reference.parent.parent?.id;
        if (uid == null) continue;
        final data = d.data();
        vendors.add(_Vendor(
          uid: uid,
          email: (data['email'] as String?)?.toLowerCase(),
          plan: (data['plan'] as String?) ?? '-',
          isActive: data['isActive'] == true,
          expiryMs: ((data['expiryDate'] as num?) ?? 0).toInt(),
          maxDevices: ((data['maxDevices'] as num?) ?? 2).toInt(),
          createdAtMs: ((data['createdAt'] as num?) ?? 0).toInt(),
        ));
      }
      vendors.sort((a, b) =>
          (a.email ?? a.uid).compareTo(b.email ?? b.uid));
      if (mounted) setState(() => _vendors = vendors);
    } catch (_) {
      if (mounted) {
        setState(() => _error =
            'Could not load vendors. Check your internet connection and try again.');
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<_Vendor> get _filtered {
    if (_query.isEmpty) return _vendors;
    final q = _query.toLowerCase();
    return _vendors
        .where((v) =>
            (v.email ?? '').contains(q) || v.uid.toLowerCase().contains(q))
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        // Same brand header as everywhere else in the app.
        title: const BrandMark(height: 28),
        actions: const [
          Center(
            child: Padding(
              padding: EdgeInsets.only(right: 14),
              child: _AdminChip(),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
            child: TextField(
              controller: _search,
              onChanged: (v) => setState(() => _query = v.trim()),
              decoration: const InputDecoration(
                labelText: 'Search vendor by email',
                prefixIcon: Icon(Icons.search),
                isDense: true,
              ),
            ),
          ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _load,
              child: _loading
                  ? ListView(children: const [
                      SizedBox(height: 120),
                      Center(
                          child: CircularProgressIndicator(
                              color: AppColors.accent)),
                    ])
                  : _error != null
                      ? ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          children: [
                            const SizedBox(height: 80),
                            Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 28),
                              child: Text(
                                _error!,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                    color: AppColors.textDim, height: 1.5),
                              ),
                            ),
                          ],
                        )
                      : ListView.builder(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                          itemCount: _filtered.length,
                          itemBuilder: (_, i) =>
                              _VendorCard(vendor: _filtered[i], onChanged: _load),
                        ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AdminChip extends StatelessWidget {
  const _AdminChip();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: AppColors.surface2,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.accent, width: 1),
      ),
      child: const Text(
        'ADMIN',
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w800,
          letterSpacing: 1.2,
          color: AppColors.accent,
        ),
      ),
    );
  }
}

class _Vendor {
  final String uid;
  final String? email;
  final String plan;
  final bool isActive;
  final int expiryMs;
  final int maxDevices;
  final int createdAtMs;

  _Vendor({
    required this.uid,
    required this.email,
    required this.plan,
    required this.isActive,
    required this.expiryMs,
    required this.maxDevices,
    required this.createdAtMs,
  });
}

String _fmtDate(int ms) {
  if (ms <= 0) return '-';
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  return '${d.day}/${d.month}/${d.year}';
}

String _ago(int ms) {
  if (ms <= 0) return 'never';
  final diff = DateTime.now().millisecondsSinceEpoch - ms;
  if (diff < 60 * 1000) return 'just now';
  if (diff < 3600 * 1000) return '${diff ~/ 60000} min ago';
  if (diff < 24 * 3600 * 1000) return '${diff ~/ 3600000} hr ago';
  return '${diff ~/ (24 * 3600000)} days ago';
}

class _VendorCard extends StatefulWidget {
  final _Vendor vendor;
  final VoidCallback onChanged;
  const _VendorCard({required this.vendor, required this.onChanged});

  @override
  State<_VendorCard> createState() => _VendorCardState();
}

class _VendorCardState extends State<_VendorCard> {
  bool _open = false;
  bool _busy = false;
  List<QueryDocumentSnapshot<Map<String, dynamic>>>? _devices;

  _Vendor get v => widget.vendor;

  Future<void> _toggle() async {
    setState(() => _busy = true);
    try {
      await FirebaseFirestore.instance
          .doc('vendors/${v.uid}/account/main')
          .set({'isActive': !v.isActive, 'updatedAt': DateTime.now().millisecondsSinceEpoch},
              SetOptions(merge: true));
      widget.onChanged();
    } catch (_) {
      _toast('Could not update. Check your connection and try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _extend() async {
    setState(() => _busy = true);
    try {
      final base = v.expiryMs > DateTime.now().millisecondsSinceEpoch
          ? v.expiryMs
          : DateTime.now().millisecondsSinceEpoch;
      await FirebaseFirestore.instance
          .doc('vendors/${v.uid}/account/main')
          .set({'expiryDate': base + 30 * 24 * 3600 * 1000, 'updatedAt': DateTime.now().millisecondsSinceEpoch},
              SetOptions(merge: true));
      widget.onChanged();
    } catch (_) {
      _toast('Could not update. Check your connection and try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setMaxDevices(int n) async {
    setState(() => _busy = true);
    try {
      await FirebaseFirestore.instance
          .doc('vendors/${v.uid}/account/main')
          .set({'maxDevices': n, 'updatedAt': DateTime.now().millisecondsSinceEpoch},
              SetOptions(merge: true));
      widget.onChanged();
    } catch (_) {
      _toast('Could not update. Check your connection and try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _loadDevices() async {
    try {
      final snap = await FirebaseFirestore.instance
          .collection('vendors/${v.uid}/devices')
          .get(const GetOptions(source: Source.server));
      if (mounted) setState(() => _devices = snap.docs);
    } catch (_) {
      if (mounted) setState(() => _devices = []);
    }
  }

  Future<void> _removeDevice(String deviceId) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove phone'),
        content: Text(
            'Remove this phone from ${v.email ?? v.uid}?\nIt frees a login '
            'slot immediately.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Remove')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      // Marker first, then delete: a removed phone that reopens the app
      // (or a heartbeat still in flight) must not recreate the slot.
      final batch = FirebaseFirestore.instance.batch();
      batch.set(
        FirebaseFirestore.instance
            .doc('vendors/${v.uid}/revokedDevices/$deviceId'),
        {'revokedAt': DateTime.now().millisecondsSinceEpoch},
      );
      batch.delete(FirebaseFirestore.instance
          .doc('vendors/${v.uid}/devices/$deviceId'));
      await batch.commit();
      await _loadDevices();
    } catch (_) {
      _toast('Could not remove. Check your connection and try again.');
    }
  }

  Future<void> _signOutAll() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Sign out all phones'),
        content: Text(
            'Remove every registered phone of ${v.email ?? v.uid}? Each phone '
            'will have to sign in again (a slot frees only after its app '
            'closes).'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Sign Out All')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      final snap = await FirebaseFirestore.instance
          .collection('vendors/${v.uid}/devices')
          .get(const GetOptions(source: Source.server));
      final batch = FirebaseFirestore.instance.batch();
      for (final d in snap.docs) {
        batch.set(
          FirebaseFirestore.instance
              .doc('vendors/${v.uid}/revokedDevices/${d.id}'),
          {'revokedAt': DateTime.now().millisecondsSinceEpoch},
        );
        batch.delete(d.reference);
      }
      await batch.commit();
      await _loadDevices();
    } catch (_) {
      _toast('Could not sign out. Check your connection and try again.');
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    final expired = v.expiryMs > 0 &&
        v.expiryMs < DateTime.now().millisecondsSinceEpoch;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border, width: 1.2),
      ),
      child: Column(
        children: [
          // Header row - tap to expand.
          InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () {
              setState(() => _open = !_open);
              if (_open) _loadDevices();
            },
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          v.email ?? v.uid,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 16.5, fontWeight: FontWeight.w800),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          'Plan: ${v.plan}    Expiry: ${_fmtDate(v.expiryMs)}    Phones: up to ${v.maxDevices}',
                          style: const TextStyle(
                              fontSize: 13, color: AppColors.textDim),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  _StatusPill(active: v.isActive, expired: expired),
                  Icon(_open ? Icons.expand_less : Icons.expand_more,
                      color: AppColors.textDim),
                ],
              ),
            ),
          ),
          if (_open)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Divider(),
                  const SizedBox(height: 4),
                  if (v.email == null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        'No email stamped yet - it appears after this vendor signs in on the new app version.',
                        style: const TextStyle(
                            fontSize: 12.5, color: AppColors.textDim, height: 1.4),
                      ),
                    ),
                  // Action buttons.
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _ActionChip(
                        label: v.isActive ? 'Block' : 'Activate',
                        icon: v.isActive ? Icons.block : Icons.check_circle,
                        danger: v.isActive,
                        busy: _busy,
                        onTap: _toggle,
                      ),
                      _ActionChip(
                        label: '+30 days',
                        icon: Icons.calendar_month,
                        busy: _busy,
                        onTap: _extend,
                      ),
                      _ActionChip(
                        label: 'Sign out all phones',
                        icon: Icons.phonelink_erase,
                        danger: true,
                        busy: _busy,
                        onTap: _signOutAll,
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  // Device limit stepper.
                  Row(
                    children: [
                      const Text('Phone limit',
                          style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700)),
                      const Spacer(),
                      _StepButton(
                        icon: Icons.remove,
                        onTap: _busy || v.maxDevices <= 1 ? null : () => _setMaxDevices(v.maxDevices - 1),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        child: Text('${v.maxDevices}',
                            style: const TextStyle(
                                fontSize: 16, fontWeight: FontWeight.w800)),
                      ),
                      _StepButton(
                        icon: Icons.add,
                        onTap: _busy || v.maxDevices >= 5 ? null : () => _setMaxDevices(v.maxDevices + 1),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  const Text('Phones',
                      style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 6),
                  if (_devices == null)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 10),
                      child: SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                              color: AppColors.accent, strokeWidth: 2.5)),
                    )
                  else if (_devices!.isEmpty)
                    const Text('No phones registered.',
                        style: TextStyle(fontSize: 13.5, color: AppColors.textDim))
                  else
                    ..._devices!.map((d) {
                      final seen =
                          ((d.data()['lastSeen'] as num?) ?? 0).toInt();
                      final online = seen >
                          DateTime.now().millisecondsSinceEpoch -
                              10 * 60 * 1000;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Row(
                          children: [
                            Icon(
                              online ? Icons.smartphone : Icons.smartphone_outlined,
                              size: 20,
                              color: online ? AppColors.ok : AppColors.textDim,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                '${d.id.length > 18 ? '${d.id.substring(0, 18)}...' : d.id}   ·   ${_ago(seen)}',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  color: online ? AppColors.text : AppColors.textDim,
                                ),
                              ),
                            ),
                            Text(
                              online ? 'ONLINE' : 'OFFLINE',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.8,
                                color: online ? AppColors.ok : AppColors.textDim,
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.delete_outline, size: 20),
                              tooltip: 'Remove phone',
                              onPressed: () => _removeDevice(d.id),
                            ),
                          ],
                        ),
                      );
                    }),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  final bool active;
  final bool expired;
  const _StatusPill({required this.active, required this.expired});

  @override
  Widget build(BuildContext context) {
    final Color c;
    final String label;
    if (!active) {
      c = AppColors.danger;
      label = 'BLOCKED';
    } else if (expired) {
      c = Colors.orange;
      label = 'EXPIRED';
    } else {
      c = AppColors.ok;
      label = 'ACTIVE';
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: c.withValues(alpha: 0.5)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.8,
          color: c,
        ),
      ),
    );
  }
}

class _ActionChip extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool danger;
  final bool busy;
  final VoidCallback onTap;
  const _ActionChip({
    required this.label,
    required this.icon,
    required this.onTap,
    this.danger = false,
    this.busy = false,
  });

  @override
  Widget build(BuildContext context) {
    final c = danger ? AppColors.danger : AppColors.accent;
    return OutlinedButton.icon(
      onPressed: busy ? null : onTap,
      style: OutlinedButton.styleFrom(
        foregroundColor: c,
        side: BorderSide(color: c.withValues(alpha: 0.6), width: 1.2),
        minimumSize: const Size(0, 40),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        textStyle: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      icon: Icon(icon, size: 18),
      label: Text(label),
    );
  }
}

class _StepButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback? onTap;
  const _StepButton({required this.icon, this.onTap});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 36,
      height: 36,
      child: IconButton.filledTonal(
        onPressed: onTap,
        style: IconButton.styleFrom(
          backgroundColor: AppColors.surface2,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
        icon: Icon(icon, size: 18, color: AppColors.text),
      ),
    );
  }
}
