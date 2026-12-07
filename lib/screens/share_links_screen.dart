import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart' show Share;

import '../app_theme.dart';
import '../config/legal.dart';
import '../data/share_links.dart';

/// Share catalog link - creates 24-hour customer web links.
///
/// - Create: the createShareLink callable returns the link URL (the
///   raw token exists only here); share it via the Android share sheet
///   or copy it.
/// - Active links list: created time, remaining time, orders count and
///   a Revoke button (revocation is instant - customers then see
///   "Link expired").
///
/// The screen takes a [ShareLinksService] so widget tests can inject a
/// fake without any Firebase dependency.
class ShareLinksScreen extends StatefulWidget {
  const ShareLinksScreen({super.key, this.uid, this.service});

  /// Signed-in vendor uid (Settings screen passes it; widget tests
  /// pass a fixed one). Null hides the list until known.
  final String? uid;

  /// Defaults to the real Firebase-backed service.
  final ShareLinksService? service;

  @override
  State<ShareLinksScreen> createState() => _ShareLinksScreenState();
}

class _ShareLinksScreenState extends State<ShareLinksScreen> {
  late final ShareLinksService _service;
  StreamSubscription? _sub;
  List<ShareLink> _links = [];
  String? _createdUrl;
  bool _creating = false;
  String _revokingId = '';

  @override
  void initState() {
    super.initState();
    _service = widget.service ?? ShareLinksService();
    _attach(widget.uid);
  }

  @override
  void didUpdateWidget(ShareLinksScreen old) {
    super.didUpdateWidget(old);
    if (old.uid != widget.uid) _attach(widget.uid);
  }

  void _toast(String msg) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _create() async {
    if (_creating) return;
    setState(() => _creating = true);
    try {
      final link = await _service.create();
      if (!mounted) return;
      setState(() {
        _createdUrl = link.url;
        _creating = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _creating = false);
      _toast(ShareLinksService.describeError(e));
    }
  }

  Future<void> _revoke(ShareLink link) async {
    if (_revokingId.isNotEmpty) return;
    setState(() => _revokingId = link.id);
    try {
      await _service.revoke(link.id);
      if (!mounted) return;
      _toast('Link revoked');
    } catch (_) {
      if (!mounted) return;
      _toast('Could not revoke. Check your connection and retry.');
    } finally {
      if (mounted) setState(() => _revokingId = '');
    }
  }

  void _attach(String? uid) {
    _sub?.cancel();
    if (uid == null) return;
    _sub = _service.watch(uid).listen((links) {
      if (mounted) setState(() => _links = links);
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Share Catalog Link')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.accent, width: 1.2),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(children: [
                  Icon(Icons.share_outlined,
                      size: 26, color: AppColors.accent),
                  SizedBox(width: 10),
                  Text('Share your catalog',
                      style:
                          TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                ]),
                const SizedBox(height: 10),
                const Text(
                  'Customers open the link on any phone or computer - no login. '
                  'They browse your catalog, build a cart and place an order. '
                  'It arrives in your Incoming tab; accepting it moves it to your Orders.',
                  style: TextStyle(
                      fontSize: 14, color: AppColors.textDim, height: 1.5),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Every link expires after 24 hours and can be revoked anytime.',
                  style: TextStyle(
                      fontSize: 14, color: AppColors.textDim, height: 1.5),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _creating ? null : _create,
            child: _creating
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                        color: AppColors.onAccent, strokeWidth: 3),
                  )
                : const Text('Create new link (valid 24 hours)'),
          ),
          const SizedBox(height: 24),
          if (_createdUrl != null) ...[
            _NewLinkCard(url: _createdUrl!),
            const SizedBox(height: 24),
          ],
          if (_links.isNotEmpty) ...[
            const Text('Your links',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            const SizedBox(height: 10),
            for (final link in _links) _LinkTile(
              link: link,
              revoking: _revokingId == link.id,
              onRevoke: () => _revoke(link),
            ),
          ] else if (_createdUrl == null) ...[
            const SizedBox(height: 8),
            Text(
              'No links yet. Create one and send it to your customers on WhatsApp.',
              textAlign: TextAlign.center,
              style:
                  TextStyle(fontSize: 14, color: AppColors.textDim, height: 1.5),
            ),
          ],
          const SizedBox(height: 24),
          Text(
            LegalLinks.shareCatalogPrivacy,
            style: const TextStyle(fontSize: 12.5, color: AppColors.textDim, height: 1.5),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}

/// The freshly created link: full URL, Share + Copy actions.
class _NewLinkCard extends StatelessWidget {
  final String url;
  const _NewLinkCard({required this.url});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface2,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.ok, width: 1.4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(children: [
            Icon(Icons.check_circle_outline, color: AppColors.ok, size: 22),
            SizedBox(width: 8),
            Text('New link created',
                style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800)),
          ]),
          const SizedBox(height: 10),
          Text(
            url,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                fontSize: 13.5, color: AppColors.accent, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    // The app theme's default is full-width (infinite
                    // min width) - fine standalone, fatal inside a Row.
                    minimumSize: const Size(160, 56),
                  ),
                  onPressed: () => Share.share(
                    'Browse our catalog and place your order here: $url',
                    subject: 'Catalog',
                  ),
                  icon: const Icon(Icons.send_outlined, size: 20),
                  label: const Text('Share'),
                ),
              ),
              const SizedBox(width: 10),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(112, 52),
                ),
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: url));
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Link copied')),
                    );
                  }
                },
                icon: const Icon(Icons.copy_outlined, size: 20),
                label: const Text('Copy'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// One row per link: remaining time, order count, revoke.
class _LinkTile extends StatelessWidget {
  final ShareLink link;
  final bool revoking;
  final VoidCallback onRevoke;
  const _LinkTile({
    required this.link,
    required this.revoking,
    required this.onRevoke,
  });

  String get _remaining {
    if (link.revoked) return 'Revoked';
    if (link.expired) return 'Expired';
    final ms = link.remainingMs;
    final h = ms ~/ (3600 * 1000);
    final m = (ms % (3600 * 1000)) ~/ (60 * 1000);
    return 'Expires in ${h}h ${m}m';
  }

  @override
  Widget build(BuildContext context) {
    final active = link.active;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: active ? AppColors.border : AppColors.danger,
          width: 1.1,
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _remaining,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: active ? AppColors.text : AppColors.danger,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${LinkDateFormat.created(link)}  \u2022  ${link.orderCount} orders',
                  style: const TextStyle(
                      fontSize: 12.5, color: AppColors.textDim),
                ),
              ],
            ),
          ),
          if (active)
            revoking
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : TextButton(
                    onPressed: onRevoke,
                    style: TextButton.styleFrom(
                      foregroundColor: AppColors.danger,
                    ),
                    child: const Text('Revoke'),
                  ),
        ],
      ),
    );
  }
}

/// Link list date formatting (avoids pulling intl just for this screen).
class LinkDateFormat {
  static String created(ShareLink link) {
    final dt = DateTime.fromMillisecondsSinceEpoch(link.createdAt);
    String two(int n) => n.toString().padLeft(2, '0');
    final months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
    ];
    return '${two(dt.day)} ${months[dt.month - 1]}, '
        '${two(dt.hour)}:${two(dt.minute)}';
  }
}
