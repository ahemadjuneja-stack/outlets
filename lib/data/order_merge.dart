// Conflict rule for ORDER documents when this phone holds a DIRTY local
// copy but the remote copy is NEWER (remoteUpdated > localUpdated).
//
// The old rule was "local dirty wins forever": the remote copy was never
// adopted, the stale local row was marked clean, and because the pull
// cursor had already moved past that document the two phones stayed
// different PERMANENTLY. The rule below guarantees convergence while
// losing as little as possible:
//
// - Fields (customer, shop, city, address, mobile, note, total, ...):
//   the NEWER remote copy wins - both phones end up identical.
// - Status: monotonic merge (`cancelled` > `packed` > `new`), so a pack
//   or cancel made on EITHER phone survives even when the other phone's
//   edit carries the newer timestamp.
// - If the merged content is identical to the remote content the row
//   becomes the clean remote copy (nothing to re-push). Otherwise the
//   merged row stays DIRTY with a fresh `updated_at`, so the next push
//   propagates the merged result (e.g. the resurrected cancel) to every
//   phone.

/// Monotonic order status: once packed or cancelled an order never goes
/// back, and a cancel always beats a concurrent pack.
String mergeOrderStatus(String local, String remote) {
  const rank = <String, int>{'new': 0, 'packed': 1, 'cancelled': 2};
  final l = rank[local] ?? 0;
  final r = rank[remote] ?? 0;
  if (r > l) return remote;
  return local;
}

/// Order columns that carry vendor edits; `updated_at` / `dirty` are the
/// sync bookkeeping and are decided by the merge itself.
const List<String> _contentColumns = [
  'customer_name',
  'shop_name',
  'city',
  'address',
  'mobile',
  'note',
  'status',
  'total',
  'items_count',
  'created_at',
];

/// Merges a dirty [local] row against a strictly newer [remote] row
/// (both use the local snake_case column names). See the library docs
/// for the rule. [now] is injectable for tests.
Map<String, dynamic> mergeDirtyOrderWithRemote(
  Map<String, dynamic> local,
  Map<String, dynamic> remote, {
  int Function()? now,
}) {
  now ??= () => DateTime.now().millisecondsSinceEpoch;
  final merged = Map<String, dynamic>.from(remote);
  merged['status'] = mergeOrderStatus(
    (local['status'] ?? 'new') as String,
    (remote['status'] ?? 'new') as String,
  );
  // Does the merged row still differ from what the remote already has?
  // Only the monotonic status can do that (a cancel/pack on THIS phone
  // beating a newer remote edit); every other field comes from the
  // remote itself. Nothing differs -> simply become the clean remote
  // copy. Something differs -> stay DIRTY with a fresh updated_at so the
  // next push propagates the merged status to every phone.
  final identical = _contentColumns.every((k) => merged[k] == remote[k]);
  if (identical) {
    merged['dirty'] = 0;
    merged['updated_at'] = (remote['updated_at'] as int? ?? 0);
  } else {
    merged['dirty'] = 1;
    merged['updated_at'] = now();
  }
  return merged;
}
