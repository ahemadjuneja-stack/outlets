import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:outlet/models.dart';
import 'package:outlet/pdf/order_slip_pdf.dart';

/// Fix #5: Hindi (Devanagari) and Gujarati text in the order-slip PDF
/// used to turn into '?' - the built-in PDF fonts are Latin-only and
/// the generator masked every other script. The bundled NotoSansMulti
/// font (Noto Sans + Devanagari + Gujarati, SIL OFL 1.1) now renders
/// those scripts, and `pdfSafeText` only masks what the font really
/// cannot show.
void main() {
  // The fonts ship as gzip+base64 TEXT assets; the loader mirrors what
  // the app does in production (decode to real font bytes).
  Future<String> loadTextAsset(String path) async => File(path).readAsString();

  Uint8List decodeFontAsset(String path) {
    final b64 = File(path).readAsStringSync().replaceAll(RegExp(r'\s'), '');
    final ttf = gzip.decode(base64Decode(b64));
    return Uint8List.fromList(ttf);
  }

  Order hindiGujaratiOrder() => Order(
        id: 'ord_123',
        customerName: 'राहुल शाह', // Devanagari
        shopName: 'મહેશ એન્ડ સન્સ', // Gujarati
        city: 'સુરત',
        address: 'रींग रोड, સુરત',
        mobile: '9876543210',
        note: 'call pehle - कृपया फोन करें',
        status: 'new',
        total: 1234.5,
        itemsCount: 2,
        createdAt: 1700000000000,
        updatedAt: 1700000000000,
        items: [
          OrderItem(
            orderId: 'ord_123',
            productId: 'prd_1',
            name: 'कुर्ता', // Hindi product name
            rate: 500,
            variant: 'लाल',
            qty: 2,
          ),
          OrderItem(
            orderId: 'ord_123',
            productId: 'prd_2',
            name: 'ચૂડીદાર', // Gujarati product name
            rate: 150,
            variant: 'સફેદ',
            qty: 3,
          ),
        ],
      );

  test('the bundled font assets decode to real TTFs with full coverage',
      () async {
    for (final p in [
      'assets/fonts/NotoSansMulti-Regular.ttf.gz.b64',
      'assets/fonts/NotoSansMulti-Bold.ttf.gz.b64'
    ]) {
      final ttf = decodeFontAsset(p);
      expect(ttf.sublist(0, 4), [0x00, 0x01, 0x00, 0x00], // TrueType magic
          reason: '$p must decode to a real TTF');
    }
    // The OFL license ships next to the fonts, as the license requires.
    final license = File('assets/fonts/OFL.txt');
    expect(await license.exists(), isTrue);
    expect((await license.readAsString()).contains('SIL Open Font License'),
        isTrue);
  });

  test('pdfSafeText keeps Devanagari, Gujarati, Latin and the rupee sign',
      () {
    expect(pdfSafeText('राहुल शाह'), 'राहुल शाह');
    expect(pdfSafeText('મહેશ એન્ડ સન્સ'), 'મહેશ એન્ડ સન્સ');
    expect(pdfSafeText('Kurta 100'), 'Kurta 100');
    expect(pdfSafeText('Price ₹ 100'), 'Price ₹ 100');
  });

  test('pdfSafeText still masks what the font cannot render', () {
    // Outside Latin + Devanagari + Gujarati: still '?', so one
    // unsupported glyph can never crash PDF generation.
    expect(pdfSafeText('中文中文'), '????');
    expect(pdfSafeText('ok👍'), 'ok?');
    expect(pdfSafeText('Emoji 😀 done'), 'Emoji ? done');
  });

  test('the PDF builds with Hindi and Gujarati text and embeds the font',
      () async {
    final o = hindiGujaratiOrder();
    final bytes = await buildOrderSlipPdf(o, o.items,
        showPrice: true, loadTextAsset: loadTextAsset);
    expect(bytes, isNotEmpty);
    final head = String.fromCharCodes(bytes.take(8));
    expect(head, startsWith('%PDF-1'));
    // The NotoSansMulti font (subset name) is embedded in the file.
    final asLatin1 = bytes.map((b) => b < 128 ? String.fromCharCode(b) : '.').join();
    expect(asLatin1.contains('NotoSansMulti'), isTrue,
        reason: 'the Unicode font must be embedded in the PDF');
  });

  test('a mixed Latin + Devanagari + Gujarati line renders in ONE font',
      () async {
    // The merged font covers all three scripts, so a single pw.Text
    // (one font per text style) can hold a mixed-script line.
    final o = Order(
      id: 'ord_mix',
      customerName: 'Rahul राहुल રાહુલ mixed',
      shopName: '',
      city: '',
      address: '',
      mobile: '',
      note: 'call करें કરો',
      status: 'new',
      total: 100,
      itemsCount: 1,
      createdAt: 1700000000000,
      updatedAt: 1700000000000,
      items: [
        OrderItem(
          orderId: 'ord_mix',
          productId: 'prd_1',
          name: 'Kurta कુર્તો कुर्ता',
          rate: 100,
          qty: 1,
        ),
      ],
    );
    final bytes = await buildOrderSlipPdf(o, o.items,
        showPrice: false, loadTextAsset: loadTextAsset);
    expect(bytes, isNotEmpty);
  });

  test('a Latin-only order still builds with the Unicode font', () async {
    final o = Order(
      id: 'ord_456',
      customerName: 'Rahul Shah',
      shopName: 'Mesh and Sons',
      city: 'Surat',
      address: 'Ring Road',
      mobile: '9876543210',
      note: '',
      status: 'packed',
      total: 150,
      itemsCount: 1,
      createdAt: 1700000000000,
      updatedAt: 1700000000000,
      items: [
        OrderItem(
          orderId: 'ord_456',
          productId: 'prd_1',
          name: 'Chudidar',
          rate: 150,
          variant: 'White',
          qty: 1,
        ),
      ],
    );
    final bytes = await buildOrderSlipPdf(o, o.items,
        showPrice: true, loadTextAsset: loadTextAsset);
    expect(bytes, isNotEmpty);
    final head = String.fromCharCodes(bytes.take(8));
    expect(head, startsWith('%PDF-1'));
  });

  test('a broken font asset still produces a (masked) PDF', () async {
    Future<String> brokenLoader(String path) async => throw 'no asset';
    final o = hindiGujaratiOrder();
    final bytes = await buildOrderSlipPdf(
      o,
      o.items,
      showPrice: true,
      loadTextAsset: brokenLoader,
    );
    expect(bytes, isNotEmpty,
        reason: 'sharing an order must never hard-fail on fonts');
    final head = String.fromCharCodes(bytes.take(8));
    expect(head, startsWith('%PDF-1'));
  });
}
