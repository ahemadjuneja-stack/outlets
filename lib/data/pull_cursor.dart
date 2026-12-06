import 'dart:convert';

/// (server time, document id) sync cursor. The id breaks ties when
/// several docs were written in the same microsecond, so pagination
/// skips nothing.
class PullCursor {
  final int us;
  final String id;
  const PullCursor(this.us, this.id);

  /// True when [a] sorts strictly after [b] in the pull ordering.
  bool after(PullCursor b) =>
      us > b.us || (us == b.us && id.compareTo(b.id) > 0);

  @override
  String toString() => 'PullCursor($us, $id)';
}

/// Encodes a cursor for SharedPreferences storage.
String encodePullCursor(PullCursor c) =>
    jsonEncode(<String, dynamic>{'us': c.us, 'id': c.id});

/// Decodes a cursor previously stored by [encodePullCursor]. Accepts the
/// very old CLIENT-clock millisecond ints as well - they become a cursor
/// with an empty id (conservative: the first page may repeat, never skip).
PullCursor? decodePullCursor(Object? stored) {
  final v = stored;
  if (v is String) {
    try {
      final m = jsonDecode(v) as Map<String, dynamic>;
      return PullCursor(m['us'] as int, m['id'] as String);
    } catch (_) {
      return null;
    }
  }
  if (v is int) return PullCursor(v * 1000, ''); // old ms cursor
  return null;
}

/// How far behind its cursor the legacy fallback keeps re-reading:
/// `updatedAt` is a CLIENT clock, which can lag the reading phone's
/// clock by hours on a mis-set device. Re-reading a week of legacy
/// docs is idempotent (they are only re-upserted) and bounded.
const int legacyFallbackLookbackMs = 7 * 24 * 3600 * 1000;

/// `startAfter` values for the legacy fallback query (docs WITHOUT a
/// syncedAt field, ordered by their client-clock `updatedAt` int).
/// Null cursor (first ever pull) starts from the beginning; otherwise
/// the cursor is rewound by the lookback window so late client clocks
/// are still seen. Subtracting from the updatedAt value can never SKIP
/// a doc: any doc with updatedAt >= cursor still sorts after the
/// rewound start, whatever its document id.
List<Object?> legacyFallbackStartAfter(PullCursor? cursor,
    {int lookbackMs = legacyFallbackLookbackMs}) {
  if (cursor == null) return const [];
  return [(cursor.us ~/ 1000) - lookbackMs, cursor.id];
}
