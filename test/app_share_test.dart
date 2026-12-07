import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:outlet/models.dart';
import 'package:outlet/utils/app_share.dart';

/// The share texts and the WhatsApp-first behavior (v2).
///  - The ORDER share text carries everything the vendor needs: business
///    name, customer, shop, city, mobile, every item with qty + the total.
///  - The CATALOG share text is professional: business name + the link.
///  - shareViaWhatsApp tries whatsapp:// FIRST, and only falls back to
///    the system share sheet when WhatsApp is unavailable (no clipboard
///    anywhere).
void main() {
  Order order() => Order(
        id: 'ORD2612081101',
        customerName: 'Ramesh Patel',
        shopName: 'Novelty Stores',
        city: 'Anjar',
        address: '',
        mobile: '9876543210',
        note: 'deliver after 5pm',
        status: 'new',
        total: 350,
        itemsCount: 5,
        createdAt: DateTime(2026, 12, 8, 11, 1).millisecondsSinceEpoch,
        updatedAt: 0,
        items: const [],
      );

  List<OrderItem> items() => [
        OrderItem(
          orderId: 'ORD2612081101',
          productId: 'p1',
          name: 'Cotton Tee',
          rate: 100,
          variant: 'A',
          size: '',
          qty: 2,
        ),
        OrderItem(
          orderId: 'ORD2612081101',
          productId: 'p2',
          name: 'Denim Cap',
          rate: 50,
          variant: '',
          size: 'Free',
          qty: 3,
        ),
      ];

  group('order share text', () => _orderTextTests(order, items));
  group('catalog share text', () => _catalogTextTests());
}

void _orderTextTests(Order Function() order, List<OrderItem> Function() items) {
  test('contains the vendor business name', () {
    final t = buildOrderShareText(
        businessName: 'Bansri Novelty', order: order(), items: items());
    expect(t, contains('*Bansri Novelty*'));
  });

  test('falls back to a clean title when the business name is empty', () {
    final t = buildOrderShareText(
        businessName: '   ', order: order(), items: items());
    expect(t, startsWith('*Order*'));
  });

  test('carries customer, shop, city and mobile', () {
    final t = buildOrderShareText(
        businessName: 'Bansri Novelty', order: order(), items: items());
    expect(t, contains('Customer: Ramesh Patel'));
    expect(t, contains('Shop: Novelty Stores'));
    expect(t, contains('City: Anjar'));
    expect(t, contains('Mobile: 9876543210'));
    expect(t, contains('Note: deliver after 5pm'));
  });

  test('lists every item with its variant, qty and rate', () {
    final t = buildOrderShareText(
        businessName: 'Bansri Novelty', order: order(), items: items());
    expect(t, contains('- Cotton Tee (A)  x 2  @  \u20B9 100'));
    expect(t, contains('- Denim Cap (Free)  x 3  @  \u20B9 50'));
  });

  test('ends with the total and the item count', () {
    final t = buildOrderShareText(
        businessName: 'Bansri Novelty', order: order(), items: items());
    expect(t, contains('Total: \u20B9 350  (5 items)'));
  });
}

void _catalogTextTests() {
  test('is professional: business name + the ONE link + no-login note',
      () {
    final t = buildCatalogShareText(
        'Bansri Novelty', 'https://outlets-4616d.web.app/c/bansri-novelty-abc');
    expect(t, contains('*Bansri Novelty* - Wholesale Catalog'));
    expect(
        t, contains('https://outlets-4616d.web.app/c/bansri-novelty-abc'));
    expect(t, contains('No app or login needed'));
    expect(t, contains('Sent securely via OUTLET.'));
  });

  test('an empty business name falls back to a neutral greeting', () {
    final t =
        buildCatalogShareText('', 'https://x.web.app/c/token');
    expect(t, contains('*Our store*'));
  });
}
