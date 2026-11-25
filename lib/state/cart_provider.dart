import 'package:flutter/foundation.dart';

import '../data/local_db.dart';
import '../models.dart';

/// The cart lives entirely in local storage so order-taking works offline.
class CartProvider extends ChangeNotifier {
  List<CartItem> items = [];

  int get count => items.fold(0, (a, i) => a + i.qty);
  double get total => items.fold(0.0, (a, i) => a + i.rate * i.qty);

  /// Current cart quantity of one product + custom variant label
  /// (the label can be stored in either the old `size` or the `variant`
  /// column, so both are checked).
  int qtyOf(String productId, String label) {
    var q = 0;
    for (final i in items) {
      if (i.productId != productId) continue;
      if (label.isEmpty) {
        if (i.size.isEmpty && i.variant.isEmpty) q += i.qty;
      } else if (i.variant == label || i.size == label) {
        q += i.qty;
      }
    }
    return q;
  }

  /// Direct cart row decrement for a product + variant label.
  /// qty 1 -> removes the row completely.
  Future<void> decrementFor(String productId, String label) async {
    CartItem? match;
    for (final i in items) {
      if (i.productId != productId) continue;
      if (label.isEmpty
          ? (i.size.isEmpty && i.variant.isEmpty)
          : (i.variant == label || i.size == label)) {
        match = i;
        break;
      }
    }
    if (match == null || match.dbId == null) return;
    if (match.qty <= 1) {
      await remove(match.dbId!);
    } else {
      await setQty(match.dbId!, match.qty - 1);
    }
  }

  Future<void> reload() async {
    items = await LocalDb.I.cartItems();
    notifyListeners();
  }

  Future<void> add(CartItem item) async {
    final existing = await LocalDb.I.findCartMerge(
      item.productId,
      item.size,
      item.variant,
    );
    if (existing != null && existing.dbId != null) {
      await LocalDb.I.updateCartQty(existing.dbId!, existing.qty + item.qty);
    } else {
      await LocalDb.I.insertCartItem(item);
    }
    await reload();
  }

  Future<void> setQty(int dbId, int qty) async {
    await LocalDb.I.updateCartQty(dbId, qty);
    await reload();
  }

  Future<void> remove(int dbId) async {
    await LocalDb.I.deleteCartItem(dbId);
    await reload();
  }

  Future<void> clear() async {
    await LocalDb.I.clearCart();
    await reload();
  }
}
