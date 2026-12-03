# Field-rule audit: `firestore.rules` vs `models.dart` `toRemoteMap()`

Checked every collection the app writes. The three issues fixed in this
change are marked **FIXED**; remaining findings are **REPORTED** (no code
change made for them here).

| Collection | Rule fields | `toRemoteMap()` fields | Verdict |
|---|---|---|---|
| `categories/{id}` | `name, photoBase64, sortIndex, deleted, updatedAt` | same | **FIXED**: `sortIndex` came from `nowMs()` (~1.7e12) but was capped at 1,000,000 → every new category was rejected. Now `0..maxTs()`. |
| `subcategories/{id}` | `categoryId, name, photoBase64, sortIndex, deleted, updatedAt` | same | **FIXED**: same `sortIndex` bug. |
| `orders/{id}` | `customerName, shopName, city, address, mobile, note, status, total, itemsCount, createdAt, updatedAt` | same | **FIXED**: `mobile` used `shortStr` (non-empty required) but `cart_screen` leaves it empty when "More details" is collapsed. Now empty/missing allowed, max 20. See REPORTED #1 below. |
| `orders/{id}/items/{id}` | `productId, name, rate, size, variant, qty, photoBase64` | same | **FIXED**: owner may now hard-delete leftover item docs (`SyncService._pushOrders`). Keys/values otherwise match. |
| `products/{id}` | `subcategoryId, name, rate, sizes, variants, variantQty, stockOutVariants, photoBase64, stockOut, deleted, updatedAt` | same | Keys match. `name` capped at 120 by `_autoName`; `rate` UI-capped at 999,999,999; `variants`/`variantQty` capped at 50 boxes; `stockOutVariants` derives from those labels. `updatedAt = nowMs() <= maxTs()`. OK. |

## REPORTED — remaining mismatches / risks

1. **Checkout text fields are unbounded.** `cart_screen.dart` has no
   `maxLength` on Shop Name / City / Address / Mobile / Note, and
   `OrdersProvider.placeOrder()` does not truncate. The rules allow
   `customerName`/`shopName` ≤ 120, `city` ≤ 80, `address` ≤ 300,
   `mobile` ≤ 20, `note` ≤ 500. A vendor who types longer text produces
   an order that `SyncService._pushOrders` cannot write (silent sync
   failure + pending rows). Fix: add `maxLength` to those TextFields or
   truncate in `placeOrder()`.

2. **`total` has no app-side ceiling.** Rule allows ≤ 1,000,000,000. Rate is
   capped at 999,999,999 and cart qty at 100,000 per line, but with enough
   lines a valid in-app cart can exceed 1e9 and be rejected. Low practical
   risk; add a checkout guard if desired.

3. **`photoBase64` is a soft cap.** Rule allows ≤ 900,000 chars (~675 KB).
   `ImageStore.import()` compresses to 1280px / quality 70 (normally well
   under), and the fallback accepts raw files up to 400 KB (base64 ≈ 546 k
   chars). No hard enforcement, so a very noisy compressed JPEG could still
   exceed the rule cap. Consider rejecting/truncating at import time.

4. **`signIn()` does not call `_ensureAccountDoc()`.** `register()` and
   `signInWithGoogle()` do. `_stampProfile()` uses `set(merge: true)`; if the
   account doc is ever missing, that becomes a CREATE with only
   `email`/`updatedAt`, which `trialCreateOk()` rejects. Not a field-shape
   mismatch, but a latent silent failure. Call `_ensureAccountDoc(uid)` in
   `signIn()` too.

Everything else checked out: `account/main` writes
(`isActive/expiryDate/maxDevices/plan/createdAt/updatedAt/email/name/ownerName/city/phone`)
match `trialCreateOk`/owner-update fields, `devices/{id}` writes
(`platform`, `lastSeen`) match `deviceOk`, order `status` is always
`new`/`packed`, item `qty` is capped at 100,000 in `CartProvider`, and all
timestamp fields are `nowMs()` which is `<= maxTs()`.
