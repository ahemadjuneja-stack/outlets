import 'dart:convert';
import 'dart:io' show gzip;
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../models.dart';

/// Order-slip PDF builder with Unicode font support.
///
/// The built-in PDF fonts are Latin-only; Hindi (Devanagari) and Gujarati
/// product and customer names used to turn into '?' - see `pdfSafeText`.
/// The bundled `NotoSansMulti` font is a merge of Noto Sans, Noto Sans
/// Devanagari and Noto Sans Gujarati (SIL Open Font License 1.1, see
/// assets/fonts/OFL.txt) and covers Latin + Devanagari + Gujarati +
/// the rupee sign.
///
/// The TTFs ship as gzip+base64 TEXT assets (`.ttf.gz.b64`): they stay
/// text-safe through every storage and review channel, and are decoded
/// to real font bytes here right before use. Regenerate them with
/// tool/build_order_slip_fonts.py.
const String _regularAsset = 'assets/fonts/NotoSansMulti-Regular.ttf.gz.b64';
const String _boldAsset = 'assets/fonts/NotoSansMulti-Bold.ttf.gz.b64';

/// The variant/size label shown next to an item on the slip.
String itemLabel(OrderItem it) => it.variant.isNotEmpty ? it.variant : it.size;

/// Characters the bundled Unicode font can render: printable Latin,
/// NBSP, ZWJ/ZWNJ, smart quotes, the rupee sign, Devanagari and
/// Gujarati. Anything outside these ranges still becomes '?' so one
/// unsupported glyph can never crash PDF generation.

/// [unicode] false means the Latin-only built-in font is in use (the
/// font assets failed to load) and every non-Latin character must be
/// replaced, exactly like the pre-Unicode slips.
///
/// Works on RUNES (code points), so an astral-plane emoji (a surrogate
/// pair in Dart's UTF-16 strings) collapses into ONE '?', not two.
String pdfSafeText(String s, {bool unicode = true}) {
  if (!unicode) return s.replaceAll(RegExp(r'[^\x20-\x7E\n]'), '?');
  return String.fromCharCodes(
      s.runes.map((r) => _slipFontCovers(r) ? r : 0x3F));
}

bool _slipFontCovers(int r) =>
    (r >= 0x20 && r <= 0x7E) || // printable Latin
    r == 0x0A || // newline
    r == 0xA0 || // no-break space
    (r >= 0x200C && r <= 0x200D) || // ZWNJ / ZWJ
    (r >= 0x2018 && r <= 0x201D) || // smart quotes
    r == 0x20B9 || // Indian rupee sign
    (r >= 0x0900 && r <= 0x097F) || // Devanagari (Hindi, Marathi, ...)
    (r >= 0x0A80 && r <= 0x0AFF); // Gujarati

class _SlipFonts {
  final pw.Font regular;
  final pw.Font bold;
  _SlipFonts(this.regular, this.bold);

  /// Loads fresh per document: sharing a slip is a rare, user-driven
  /// action and the decode+parse is nothing next to the PDF build, so
  /// there is no process-wide cache to go stale or to fight in tests.
  static Future<_SlipFonts> load(
      Future<String> Function(String path) loadTextAsset) async {
    return _SlipFonts(
      pw.Font.ttf(await _decodeFontAsset(_regularAsset, loadTextAsset)),
      pw.Font.ttf(await _decodeFontAsset(_boldAsset, loadTextAsset)),
    );
  }

  /// asset text (wrapped base64 of gzip of the TTF) -> font bytes.
  static Future<ByteData> _decodeFontAsset(
      String path, Future<String> Function(String path) loadTextAsset) async {
    // Standard 76-column wrapped base64: strip ALL whitespace (line
    // breaks, a possible trailing newline) before decoding.
    final b64 = (await loadTextAsset(path)).replaceAll(RegExp(r'\s'), '');
    final ttf = Uint8List.fromList(gzip.decode(base64Decode(b64)));
    return ByteData.view(ttf.buffer, ttf.offsetInBytes, ttf.lengthInBytes);
  }
}

/// Builds the shareable order slip. [loadTextAsset] is injectable so
/// tests can feed the bundled font assets; production reads them from
/// the app assets via [rootBundle]. If the fonts cannot be loaded the
/// PDF is still produced with the built-in Latin font (and non-Latin
/// text is masked), so sharing an order can never hard-fail on fonts.
Future<List<int>> buildOrderSlipPdf(
  Order o,
  List<OrderItem> items, {
  required bool showPrice,
  Future<String> Function(String path)? loadTextAsset,
}) async {
  _SlipFonts? fonts;
  try {
    fonts = await _SlipFonts.load(loadTextAsset ?? rootBundle.loadString);
  } catch (_) {
    fonts = null; // built-in Latin font, masked text
  }
  final f = fonts;
  final unicode = f != null;
  String safe(String s) => pdfSafeText(s, unicode: unicode);

  final dt = DateTime.fromMillisecondsSinceEpoch(o.createdAt);
  final when = DateFormat('dd MMM yyyy, hh:mm a').format(dt);
  final doc = pw.Document(
    theme: unicode
        ? pw.ThemeData.withFont(base: f.regular, bold: f.bold)
        : null,
  );
  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(28),
      build: (context) => [
        pw.Text('OUTLET',
            style: pw.TextStyle(
                fontSize: 24,
                fontWeight: pw.FontWeight.bold,
                font: unicode ? f.bold : null)),
        pw.SizedBox(height: 4),
        pw.Text('Order ${safe(o.id)}',
            style: const pw.TextStyle(fontSize: 13)),
        pw.SizedBox(height: 12),
        pw.Text('Date: $when'),
        pw.Text('Customer: ${safe(o.customerName)}'),
        if (o.shopName.isNotEmpty) pw.Text('Shop: ${safe(o.shopName)}'),
        if (o.city.isNotEmpty) pw.Text('City: ${safe(o.city)}'),
        if (o.mobile.isNotEmpty) pw.Text('Mobile: ${safe(o.mobile)}'),
        if (o.address.isNotEmpty) pw.Text('Address: ${safe(o.address)}'),
        if (o.note.isNotEmpty) pw.Text('Note: ${safe(o.note)}'),
        pw.Divider(),
        for (var i = 0; i < items.length; i++)
          pw.Padding(
            padding: const pw.EdgeInsets.symmetric(vertical: 3),
            child: pw.Text(
              '${i + 1}. ${safe(items[i].name)}'
              '${itemLabel(items[i]).isEmpty ? '' : ' (${safe(itemLabel(items[i]))})'}'
              ' x ${items[i].qty}'
              '${showPrice ? '  Rs. ${items[i].rate.toStringAsFixed(2)}' : ''}',
            ),
          ),
        pw.Divider(),
        pw.Text('Total items: ${items.length}'),
        if (showPrice)
          pw.Text('Total: Rs. ${o.total.toStringAsFixed(2)}',
              style: pw.TextStyle(
                  fontWeight: pw.FontWeight.bold,
                  fontSize: 15,
                  font: unicode ? f.bold : null)),
      ],
    ),
  );
  return doc.save();
}
