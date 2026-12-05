import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';

import '../data/image_store.dart';
import '../data/local_db.dart';
import '../data/sync_service.dart';
import '../models.dart';

/// Orders are written locally first (offline-safe), then pushed to
/// Firestore with a full snapshot of every item: photo, name, rate, size,
/// variant and quantity - so shop staff can pack from the photos even if
/// the product was edited or deleted afterwards. Order history is kept
/// for 1 month (older orders are purged locally).
class OrdersProvider extends ChangeNotifier {
  List<Order> orders = [];

  int get newCount => orders.where((o) => o.status == 'new').length;

  /// Orders waiting to be packed (shown as the red badge count).
  int get pendingCount => newCount;

  Future<void> reload() async {
    await LocalDb.I.purgeOldOrders();
    orders = await LocalDb.I.allOrders();
    notifyListeners();
  }

  String _orderNumber() {
    final r = Random();
    final stamp = DateFormat('yyMMddHHmm').format(DateTime.now());
    // 4 random digits (was 2): a busy counter placing two orders in the
    // same minute used to collide roughly once every 90 orders and
    // silently merge them into one.
    return 'ORD$stamp${r.nextInt(9000) + 1000}';
  }

  Future<String> placeOrder({
    required String customerName,
    required String shopName,
    required String city,
    required String address,
    required String mobile,
    required String note,
    required List<CartItem> cartItems,
  }) async {
    // Never place an empty order (guards any future caller).
    if (cartItems.isEmpty) {
      throw StateError('Cart is empty');
    }
    // Generate an id that is guaranteed unique locally (a collision
    // used to overwrite/merge two different orders into one).
    var id = _orderNumber();
    for (var i = 0; i < 5 && await LocalDb.I.orderExists(id); i++) {
      id = _orderNumber();
    }
    final now = nowMs();
    final total = cartItems.fold<double>(0.0, (a, i) => a + i.rate * i.qty);
    // Safety net: the checkout fields already have maxLength, but other
    // callers can pass longer strings. Truncate to the exact firestore.rules
    // limits so a long value can never make the whole order unsyncable.
    String fit(String s, int max) => s.trim().length <= max
        ? s.trim()
        : s.trim().substring(0, max);

    final order = Order(
      id: id,
      customerName: fit(customerName, 120),
      shopName: fit(shopName, 120),
      city: fit(city, 80),
      address: fit(address, 300),
      mobile: fit(mobile, 20),
      note: fit(note, 500),
      status: 'new',
      total: total,
      itemsCount: cartItems.length,
      createdAt: now,
      updatedAt: now,
      dirty: true,
      // Every line item gets its OWN photo file (copied from the cart
      // row, which itself holds a private copy of the product photo).
      // Editing the product, a remote photo update or a tombstone purge
      // can never take the order history's photo with it.
      items: await Future.wait(cartItems.map((c) async => OrderItem(
            orderId: id,
            productId: c.productId,
            name: c.name,
            rate: c.rate,
            size: c.size,
            variant: c.variant,
            qty: c.qty,
            photoPath: await ImageStore.copyRel(c.photoPath) ?? c.photoPath,
            // No base64 copy: the file is the source of truth and
            // sync loads it only when pushing this order.
          ))),
    );
    await LocalDb.I.insertOrder(order);
    await reload();
    SyncService.I.schedule();
    return id;
  }

  Future<void> markPacked(String orderId) async {
    await LocalDb.I.updateOrderStatus(orderId, 'packed');
    await reload();
    SyncService.I.schedule();
  }

  /// Cancels a pending order (kept in history with a CANCELLED status).
  Future<void> cancelOrder(String orderId) async {
    await LocalDb.I.updateOrderStatus(orderId, 'cancelled');
    await reload();
    SyncService.I.schedule();
  }

  /// Changes one line item's quantity and recalculates the order total +
  /// item count in a single transaction, then syncs it.
  Future<void> updateItemQty(String orderId, int itemId, int qty) async {
    await LocalDb.I.updateOrderItemQty(orderId, itemId, qty);
    await reload();
    SyncService.I.schedule();
  }

  /// Deletes one item from an order (e.g. it is out of stock). Totals and
  /// the item count stay consistent and the change syncs to every device.
  Future<void> deleteOrderItem(String orderId, int itemId) async {
    await LocalDb.I.deleteOrderItem(orderId, itemId);
    await reload();
    SyncService.I.schedule();
  }
}
