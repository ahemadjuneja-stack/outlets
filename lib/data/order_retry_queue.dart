import 'dart:convert';

/// Orders that were SKIPPED during a pull (their push on another device
/// was still incomplete, or applying them failed) and must be retried
/// on a later pull even though the pull cursor has already moved past
/// them. Without this queue one bad order would either block the whole
/// pull forever or be silently dropped.
///
/// Persisted as a small JSON map in SharedPreferences; carries only
/// order IDs, never customer data.
class OrderRetryQueue {
  /// SharedPreferences key (reset together with the pull cursors when
  /// the vendor switches account).
  static const String storeKey = 'sync_order_retry_ids';

  /// Give up on an order after this many skipped attempts - a doc that
  /// is permanently broken (e.g. corrupted beyond parsing) must not be
  /// retried forever. The failure stays visible in the SyncPill.
  static const int maxAttempts = 25;

  final Map<String, int> _attemptsById;

  OrderRetryQueue._(this._attemptsById);

  factory OrderRetryQueue.empty() => OrderRetryQueue._(<String, int>{});

  /// Parses the persisted value; `null` / broken JSON means empty.
  factory OrderRetryQueue.decode(String? stored) {
    if (stored == null || stored.isEmpty) return OrderRetryQueue.empty();
    try {
      final m = jsonDecode(stored);
      if (m is Map<String, dynamic>) {
        return OrderRetryQueue._(m.map((k, v) =>
            MapEntry(k, v is num ? v.toInt() : 1)));
      }
    } catch (_) {}
    return OrderRetryQueue.empty();
  }

  String encode() => jsonEncode(_attemptsById);

  /// IDs still waiting to be retried.
  Iterable<String> get ids => _attemptsById.keys.toList(growable: false);

  bool get isEmpty => _attemptsById.isEmpty;

  bool contains(String id) => _attemptsById.containsKey(id);

  /// Records that a pull attempt on [id] failed / was incomplete.
  /// Returns true when the queue changed; once [maxAttempts] is reached
  /// the order is dropped (returns false) so it is not retried forever.
  bool recordSkip(String id) {
    final n = (_attemptsById[id] ?? 0) + 1;
    if (n >= maxAttempts) {
      if (_attemptsById.remove(id) == null) return false;
      return true;
    }
    _attemptsById[id] = n;
    return true;
  }

  /// Records that [id] applied cleanly (or no longer needs a retry).
  /// Returns true when the queue changed.
  bool recordSuccess(String id) => _attemptsById.remove(id) != null;
}
