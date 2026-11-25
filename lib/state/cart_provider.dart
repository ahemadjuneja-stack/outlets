import 'package:flutter/foundation.dart';

import '../data/local_db.dart';
import '../models.dart';

/// The cart lives entirely in local storage so order-taking works offline.
class CartProvider extends ChangeNotifier {
  List<CartItem> items = [];

  int get count => items.fold(0, (a, i) => a + i.qty);
  double get total => items.fold(0.0, (a, i) => a + i.rate * i.qty);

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
