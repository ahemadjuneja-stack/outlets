import 'package:cloud_firestore/cloud_firestore.dart' hide Order;
import 'package:share_plus/share_plus.dart' show Share;
import 'package:url_launcher/url_launcher.dart';

import '../app_theme.dart';
import '../models.dart';

/// Test hooks: the real plugins (url_launcher / share_plus) need
/// platform channels that the test VM does not have. A test injects
/// recorders here to verify the WhatsApp-FIRST flow.
Future<bool> Function(Uri uri)? urlLauncherForTest;
Future<void> Function(String text)? systemSharerForTest;

/// WhatsApp-first sharing (v2). NO clipboard anywhere in the app: the
/// user taps Share, WhatsApp opens with the text pre-filled.
///
/// 1. Try the WhatsApp deep link (whatsapp://send?text=...) - opens the
///    WhatsApp chat picker directly. This is what the vendor expects.
/// 2. WhatsApp missing / blocked -> fall back to the SYSTEM share sheet
///    (share_plus), which offers every installed messaging app.
Future<void> shareViaWhatsApp(String text) async {
  final uri = Uri(scheme: 'whatsapp', host: 'send',
      queryParameters: <String, String>{'text': text});
  try {
    final launch = urlLauncherForTest;
    final ok = launch != null
        ? await launch(uri)
        : await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (ok) return;
  } catch (_) {
    // WhatsApp not installed or the URL was rejected - use the sheet.
  }
  final share = systemSharerForTest;
  if (share != null) {
    return share(text);
  }
  await Share.share(text);
}

/// Builds the professional CATALOG invitation. STRICT OUTLET branding
/// (v3): the message and its preview carry "OUTLET" - never the
/// vendor's profile/shop name (no "Beauty Store" leaks) and never a
/// name fetched from Firestore (which also removes a network round
/// trip from the share flow). The URL opens the catalog where the
/// customer can browse and place an order without any login.
String buildCatalogShareText(String url) {
  return '*OUTLET* - Wholesale Catalog\n\n'
      'Browse our full catalog and place your order directly here:\n'
      '$url\n\n'
      'No app or login needed - it opens right in the browser.\n'
      'Sent securely via OUTLET.';
}

/// Builds the ORDER summary a vendor shares onward (to their staff /
/// supplier / WhatsApp groups): vendor business name, customer details,
/// every item with quantities and the total. Numbers come from the
/// order as stored locally (the server already recomputed the total at
/// submit time).
String buildOrderShareText({
  required String businessName,
  required Order order,
  required List<OrderItem> items,
}) {
  final b = StringBuffer();
  final name = businessName.trim().isNotEmpty
      ? businessName.trim()
      : 'Order';
  b.writeln('*$name* - Order ${order.id}');
  final dt = DateTime.fromMillisecondsSinceEpoch(order.createdAt);
  b.writeln('${_two(dt.day)}.${_two(dt.month)}.${dt.year}'
      '  ${_two(dt.hour)}:${_two(dt.minute)}');
  b.writeln();
  b.writeln('Customer: ${order.customerName}');
  if (order.shopName.isNotEmpty) b.writeln('Shop: ${order.shopName}');
  if (order.city.isNotEmpty) b.writeln('City: ${order.city}');
  if (order.mobile.isNotEmpty) b.writeln('Mobile: ${order.mobile}');
  if (order.note.isNotEmpty) b.writeln('Note: ${order.note}');
  b.writeln();
  b.writeln('Items:');
  for (final it in items) {
    final variant = it.variant.isNotEmpty
        ? it.variant
        : (it.size.isNotEmpty ? it.size : '');
    final label = variant.isEmpty ? it.name : '${it.name} ($variant)';
    b.writeln('- $label  x ${it.qty}  @  ${money(it.rate)}');
  }
  b.writeln();
  b.write('Total: ${money(order.total)}'
      '  (${order.itemsCount} item${order.itemsCount == 1 ? '' : 's'})');
  return b.toString();
}

/// Fetches the vendor's business name for the ORDER share text (the
/// vendor sharing their own order onward). Offline-safe: falls back to
/// the cached Firestore copy, then to 'OUTLET'. The CATALOG share text
/// does NOT use this anymore - it is strictly OUTLET-branded.
Future<String> fetchBusinessName({String? uid}) async {
  if (uid == null || uid.isEmpty) return 'OUTLET';
  try {
    final snap = await FirebaseFirestore.instance
        .doc('vendors/$uid/account/main')
        .get();
    final name = (snap.data()?['name'] ?? '') as String;
    return name.trim().isNotEmpty ? name.trim() : 'OUTLET';
  } catch (_) {
    return 'OUTLET';
  }
}

String _two(int n) => n.toString().padLeft(2, '0');
