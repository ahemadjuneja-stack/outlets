import 'package:flutter_test/flutter_test.dart';
import 'package:outlet/data/order_retry_queue.dart';
import 'package:outlet/data/pull_cursor.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Sync-pull mechanics (fixes #1 and #3):
///
/// - #1: an order whose push on another device is still incomplete (or
///   that fails to apply) must be SKIPPED - the pull continues with the
///   orders behind it and the cursor moves past it - and it must be
///   retried on a later pull through the retry queue.
/// - #3: documents written by OLD app versions carry no `syncedAt`, so
///   the cursor queries never see them. The legacy fallback re-reads
///   them by `updatedAt` with its own cursor and a lookback window so a
///   lagging client clock cannot hide a document.
void main() {
  group('PullCursor', () {
    test('encode/decode round trip', () {
      const c = PullCursor(1234567890, 'ord_5');
      final decoded = decodePullCursor(encodePullCursor(c));
      expect(decoded, isNotNull);
      expect(decoded!.us, 1234567890);
      expect(decoded.id, 'ord_5');
    });

    test('null / garbage decodes to null (pull restarts from the top)', () {
      expect(decodePullCursor(null), isNull);
      expect(decodePullCursor('not json'), isNull);
      expect(decodePullCursor(42.5), isNull);
    });

    test('old CLIENT-millisecond ints become a conservative cursor', () {
      final decoded = decodePullCursor(1700000000000);
      expect(decoded!.us, 1700000000000 * 1000);
      expect(decoded.id, '');
    });

    test('after() orders by time, then by document id', () {
      expect(const PullCursor(10, 'a').after(const PullCursor(9, 'z')), isTrue);
      expect(
          const PullCursor(10, 'b').after(const PullCursor(10, 'a')), isTrue);
      expect(
          const PullCursor(10, 'a').after(const PullCursor(10, 'b')), isFalse);
      expect(
          const PullCursor(9, 'z').after(const PullCursor(10, 'a')), isFalse);
    });

    test('persists through SharedPreferences', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      const c = PullCursor(77, 'x');
      await prefs.setString('k', encodePullCursor(c));
      final back = decodePullCursor(prefs.get('k'));
      expect(back!.us, 77);
      expect(back.id, 'x');
    });
  });

  group('legacy fallback cursor (fix #3)', () {
    test('first ever pull starts from the beginning', () {
      expect(legacyFallbackStartAfter(null), const <Object?>[]);
    });

    test('the cursor is rewound by the lookback window', () {
      // Cursor at updatedAt = 100000 ms, doc 'b'. The next legacy pull
      // starts 7 days earlier so late client clocks are still seen.
      final values =
          legacyFallbackStartAfter(const PullCursor(100000 * 1000, 'b'));
      expect(values, hasLength(2));
      expect(values[0], 100000 - legacyFallbackLookbackMs);
      expect(values[1], 'b');
    });

    test('rewinding can never skip a document at the cursor itself', () {
      const cursor = PullCursor(100000 * 1000, 'b');
      final values = legacyFallbackStartAfter(cursor);
      // A doc with the SAME updatedAt as the cursor sorts after the
      // rewound start value whatever its id, so it is re-read (not
      // skipped): 100000 - lookback < 100000.
      expect(values[0] as int, lessThan(100000));
    });
  });

  group('OrderRetryQueue (fix #1)', () {
    test('starts empty', () {
      final q = OrderRetryQueue.decode(null);
      expect(q.isEmpty, isTrue);
      expect(q.ids, isEmpty);
    });

    test('a skipped order is queued for the next pull', () {
      final q = OrderRetryQueue.empty();
      expect(q.recordSkip('ord_bad'), isTrue);
      expect(q.contains('ord_bad'), isTrue);
      expect(q.isEmpty, isFalse);
    });

    test('a successful apply removes the order from the queue', () {
      final q = OrderRetryQueue.empty();
      q.recordSkip('ord_bad');
      expect(q.recordSuccess('ord_bad'), isTrue);
      expect(q.isEmpty, isTrue);
      // success on an unknown id is a no-op
      expect(q.recordSuccess('ord_other'), isFalse);
    });

    test('survives a persistence round trip', () {
      final q = OrderRetryQueue.empty();
      q.recordSkip('ord_a');
      q.recordSkip('ord_b');
      q.recordSkip('ord_a');
      final restored = OrderRetryQueue.decode(q.encode());
      expect(restored.contains('ord_a'), isTrue);
      expect(restored.contains('ord_b'), isTrue);
      // the second skip of ord_a incremented its attempt count
      final again = OrderRetryQueue.decode(restored.encode());
      expect(again.encode(), restored.encode());
    });

    test('a permanently broken order stops being retried', () {
      final q = OrderRetryQueue.empty();
      for (var i = 0; i < OrderRetryQueue.maxAttempts; i++) {
        q.recordSkip('ord_stuck');
      }
      expect(q.contains('ord_stuck'), isFalse,
          reason: 'the final failed attempt drops the order instead of '
              'queueing it forever');
      expect(q.isEmpty, isTrue);
    });

    test('garbage persisted JSON decodes to an empty queue', () {
      final q = OrderRetryQueue.decode('{broken json');
      expect(q.isEmpty, isTrue);
    });

    test('persists through SharedPreferences', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        OrderRetryQueue.storeKey: '{"ord_1": 2}',
      });
      final prefs = await SharedPreferences.getInstance();
      final q =
          OrderRetryQueue.decode(prefs.getString(OrderRetryQueue.storeKey));
      expect(q.contains('ord_1'), isTrue);
    });
  });
}
