# Firestore rules tests

Emulator-based tests for `../firestore.rules`. They verify that the exact
payloads produced by `lib/models.dart`'s `toRemoteMap()` methods (and by
`SyncService`) are accepted, that the three fixed rules behave correctly,
and that cross-vendor / unauthenticated access stays denied.

## Run

```bash
cd rules-tests
npm install
npm run test:emulator
```

Requires Java (the Firestore emulator is a JAR) and network access on first
run (Firebase CLI downloads the emulator). No real Firebase project or
credentials are needed — `initializeTestEnvironment` injects the rules from
`../firestore.rules` directly into the emulator.

`npm test` runs the Node test file alone and is meant to be invoked from
`firebase emulators:exec` (see `test:emulator`).

## What is covered

1. `sortIndex` of a category / subcategory equals `nowMs()` (~1.7e12) and is
   accepted; values above `maxTs()` are still rejected.
2. An order with `mobile: ''` or with the `mobile` key absent is accepted;
   a >20-char mobile is rejected; a real mobile is accepted.
3. The owner (and admin) can hard-delete `orders/{id}/items/{itemId}` docs,
   which `SyncService._pushOrders` needs when line items shrink. Another
   vendor cannot, and the owner still cannot delete the order document itself.
4. Reads and writes under another vendor's subtree are denied, as is
   unauthenticated access; an unverified admin email gets no admin rights.
5. Verbatim `toRemoteMap()` shapes for category, subcategory, product, order
   and order item are accepted.
6. Representative out-of-range field values are rejected.
7. `syncedAt` accepts `serverTimestamp()` and rejects a client-forged
   `Timestamp`; legacy docs without the field are still valid.
8. Cross-device scenario: device B syncs a newer order first, then the
   offline device A uploads an order with an OLDER client `updatedAt` but
   a fresh server `syncedAt` - B's `syncedAt` pull must receive A's order.
