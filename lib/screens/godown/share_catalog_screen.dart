import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app_theme.dart';
import '../../config/legal.dart';
import '../../data/share_catalog.dart';
import '../../state/auth_provider.dart';
import '../../utils/app_share.dart';
import '../../widgets/error_boundary.dart';

/// Share Catalog Link (v2) - ONE link per vendor, NO expiry.
///
/// The vendor's single professional link
///   <base>/c/<shop-slug>-<random>
/// is created on first use and REUSED forever after (same URL from any
/// device, same WhatsApp preview). From here the vendor can:
///   - Share it on WhatsApp (deep link first, system sheet fallback),
///   - Revoke it (customers instantly see "Link revoked"),
///   - Create a new link (revokes the old one first - old Storage
///     thumbnails are deleted, the URL changes).
class ShareCatalogScreen extends StatefulWidget {
  const ShareCatalogScreen({super.key, this.uid, this.service});

  /// Signed-in vendor uid. Null hides the actions until known.
  final String? uid;

  /// Defaults to the real Firebase-backed service (tests inject a fake).
  final ShareCatalogService? service;

  @override
  State<ShareCatalogScreen> createState() => _ShareCatalogScreenState();
}

class _ShareCatalogScreenState extends State<ShareCatalogScreen> {
  late final ShareCatalogService _service;
  StreamSubscription? _sub;
  ShareLinkInfo? _link;
  bool _busy = false;
  String _busyLabel = '';
  /// True until the watch() stream delivers its first value - keeps the
  /// status card from flashing "No link yet" while the link doc loads.
  bool _checking = true;

  @override
  void initState() {
    super.initState();
    _service = widget.service ?? ShareCatalogService();
    _attach(widget.uid);
  }

  @override
  void didUpdateWidget(ShareCatalogScreen old) {
    super.didUpdateWidget(old);
    if (old.uid != widget.uid) _attach(widget.uid);
  }

  void _attach(String? uid) {
    _sub?.cancel();
    _link = null;
    _checking = uid != null;
    if (uid == null) return;
    _sub = _service.watch(uid).listen((link) {
      if (mounted) setState(() { _link = link; _checking = false; });
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<String> _businessName() =>
      fetchBusinessName(uid: context.read<AuthProvider>().uid);

  /// Share on WhatsApp: reuses the active link, or creates it first.
  Future<void> _share() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _busyLabel = _link == null || _link!.revoked
          ? 'Preparing your link…'
          : 'Opening WhatsApp…';
    });
    try {
      var link = (_link != null && !_link!.revoked) ? _link : null;
      link ??= await _service.createOrGet();
      // The link exists NOW - show it immediately. The vendor sees the
      // active link and can share again without leaving and returning.
      if (mounted) setState(() { _link = link; _checking = false; });
      final name = await _businessName();
      await shareViaWhatsApp(buildCatalogShareText(name, link.url));
    } catch (e) {
      _toast(ShareCatalogService.describeError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Create new link: revokes the old one first (old token index and
  /// Storage thumbnails deleted), then creates a fresh URL.
  Future<void> _regenerate() async {
    if (_busy) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: const Text('Create a new link?'),
        content: const Text(
          'Your current link stops working immediately and a NEW link is '
          'created. Share the new link with your customers - the old one '
          'cannot be restored.',
          style: TextStyle(height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dCtx, true),
            child: const Text('Create New Link'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() {
      _busy = true;
      _busyLabel = 'Creating a new link…';
    });
    try {
      // Revoke first (spec: "Create new link = revoke old, then create"),
      // then create the fresh one. When no link exists yet, skip revoke.
      if (_link != null && !_link!.revoked) {
        await _service.revoke();
      }
      final fresh = await _service.createOrGet(regenerate: true);
      // The new link is live immediately - no re-enter needed.
      if (mounted) setState(() { _link = fresh; _checking = false; });
      _toast('New link created - share it with your customers');
    } catch (e) {
      _toast(ShareCatalogService.describeError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _revoke() async {
    if (_busy) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: const Text('Revoke this link?'),
        content: const Text(
          'Everyone with the link loses access immediately. Your catalog '
          'stays untouched - you can create a new link anytime.',
          style: TextStyle(height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.danger,
              foregroundColor: Colors.black,
            ),
            onPressed: () => Navigator.pop(dCtx, true),
            child: const Text('Revoke'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() {
      _busy = true;
      _busyLabel = 'Revoking…';
    });
    try {
      await _service.revoke();
      _toast('Link revoked - customers can no longer open it');
    } catch (_) {
      _toast('Could not revoke. Check your connection and retry.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final active = _link != null && !_link!.revoked;
    return FeatureBoundary(
      feature: 'ShareCatalog',
      child: Scaffold(
        appBar: AppBar(title: const Text('Share Catalog Link')),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _statusCard(active),
            const SizedBox(height: 16),
            FilledButton.icon(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
              onPressed: _busy ? null : _share,
              icon: _busy
                  ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                          color: AppColors.onAccent, strokeWidth: 3))
                  : const Icon(Icons.send_outlined, size: 22),
              label: Text(
                _busy ? _busyLabel : 'Share on WhatsApp',
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              'WhatsApp opens with your catalog message pre-filled - just '
              'pick the customer. If WhatsApp is not installed, the normal '
              'share menu opens instead.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: AppColors.textDim, height: 1.5),
            ),
            const SizedBox(height: 22),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.text,
                      side: const BorderSide(color: AppColors.border, width: 1.4),
                      minimumSize: const Size.fromHeight(50),
                    ),
                    onPressed: _busy ? null : _regenerate,
                    icon: const Icon(Icons.autorenew, size: 21),
                    label: const Text('Create New Link',
                        style: TextStyle(fontWeight: FontWeight.w800)),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor:
                          active ? AppColors.danger : AppColors.textDim,
                      side: BorderSide(
                          color: active
                              ? AppColors.danger
                              : AppColors.border,
                          width: 1.4),
                      minimumSize: const Size.fromHeight(50),
                    ),
                    onPressed: (!active || _busy) ? null : _revoke,
                    icon: const Icon(Icons.link_off, size: 21),
                    label: const Text('Revoke Link',
                        style: TextStyle(fontWeight: FontWeight.w800)),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 24),
            Text(
              LegalLinks.shareCatalogPrivacy,
              style: const TextStyle(
                  fontSize: 12.5, color: AppColors.textDim, height: 1.5),
            ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }

  Widget _statusCard(bool active) {
    final link = _link;
    final preparing = _busy && link == null;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: active ? AppColors.ok : AppColors.border,
          width: 1.4,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            if (preparing || _checking)
              const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2.6),
              )
            else
              Icon(
                active ? Icons.check_circle_outline : Icons.link_outlined,
                size: 24,
                color: active ? AppColors.ok : AppColors.accent,
              ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                preparing
                    ? 'Preparing your catalog link…'
                    : (_checking
                        ? 'Checking your link…'
                        : (active
                            ? 'Your catalog link is active'
                            : (link == null ? 'No link yet' : 'Link revoked'))),
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
              ),
            ),
          ]),
          const SizedBox(height: 10),
          if (active && link != null) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.surface2,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                link.url,
                style: const TextStyle(
                  fontSize: 13.5,
                  color: AppColors.accent,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(height: 10),
            const Text(
              'This ONE link is your permanent catalog address. It never '
              'expires - customers can order anytime. Anyone who has it can '
              'browse your catalog and place an order (name, shop, city, '
              'mobile and a note are collected at checkout).',
              style: TextStyle(fontSize: 13.5, color: AppColors.textDim, height: 1.5),
            ),
          ] else ...[
            const Text(
              'Create your catalog link once - then share the SAME link '
              'with every customer, from any device. It never expires and '
              'works until you revoke it.',
              style: TextStyle(fontSize: 13.5, color: AppColors.textDim, height: 1.5),
            ),
          ],
        ],
      ),
    );
  }
}
