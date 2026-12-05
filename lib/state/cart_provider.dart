import 'package:flutter/foundation.dart';

import '../data/image_store.dart';
import '../data/local_db.dart';
import '../models.dart';

/// The cart lives entirely in local storage so order-taking works offline.
class CartProvider extends ChangeNotifier {
  List<CartItem> items = [];

  int get count => items.fold(0, (a, i) => a + i.qty);
  double get total => items.fold(0.0, (a, i) => a + i.rate * i.qty);

  /// ALL writes go through ONE queue: each mutation waits for the
  /// previous one. A rapid double-tap on "+" used to interleave (two
  /// rows for the same product + variant, or silently lost increments) -
  /// with the queue every tap lands exactly once, in order.
  Future<void> _queue = Future.value();

  Future<void> _enqueue(Future<void> Function() action) {
    final task = _queue.then((_) => action());
    // Keep the chain alive even if one action throws.
    _queue = task.then((_) {}, onError: (_) {});
    return task;
  }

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

  /// Adds an item: if a row for the same product + variant already
  /// exists it steps that row by +1 (NOT +item.qty), so two fast taps
  /// on a fresh product give default + 1 - never default + default.
  Future<void> add(CartItem item) => _enqueue(() async {
    final existing = await LocalDb.I.findCartMerge(
      item.productId,
      item.size,
      item.variant,
    );
    if (existing != null && existing.dbId != null) {
      await LocalDb.I.updateCartQty(existing.dbId!, existing.qty + 1);
    } else {
      // PRIVATE photo copy for this cart line: the product's file can be
      // replaced by a remote update at any moment, and the cart photo
      // (and later the order's photo) must not die with it.
      item.photoPath = await ImageStore.copyRel(item.photoPath) ?? item.photoPath;
      await LocalDb.I.insertCartItem(item);
    }
    await reload();
  });

  Future<void> setQty(int dbId, int qty) => _enqueue(() async {
    await LocalDb.I.updateCartQty(dbId, qty);
    await reload();
  });

  /// Relative step for one cart row (double-tap safe: each tap is
  /// queued and computed from the LATEST stored quantity).
  /// qty 1 -> a negative step does nothing (use [remove] instead).
  Future<void> stepQty(int dbId, int delta) => _enqueue(() async {
    CartItem? row;
    for (final i in items) {
      if (i.dbId == dbId) {
        row = i;
        break;
      }
    }
    if (row == null) return;
    final next = row.qty + delta;
    if (next < 1) return; // removing is the remove button's job
    if (next > 100000) return; // sync-rule cap for order item qty
    await LocalDb.I.updateCartQty(dbId, next);
    await reload();
  });

  Future<void> remove(int dbId) => _enqueue(() async {
    await LocalDb.I.deleteCartItem(dbId);
    await reload();
  });

  Future<void> clear() => _enqueue(() async {
    await LocalDb.I.clearCart();
    await reload();
  });
}
