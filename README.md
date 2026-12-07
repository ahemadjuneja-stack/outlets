# OUTLET

Offline-first mobile catalog, order-taking and godown/staff order-packing app built with **Flutter + Dart** (a real Android app, not a PWA).

- Deep dark blue theme (`#070D19` background, `#0D182C` cards, clean borders, one golden accent `#F5B942`)
- Photo-first, minimal gallery look (dFolio inspired) with big buttons for easy use
- Two bottom tabs only: **Catalog** and **Godown**
- ~75% offline: everything is stored locally (SQLite), photos live in the app's private storage
- ~25% online: Firebase Auth + Cloud Firestore sync, subscription control and in-app OTA updates

> Note: products use a single **free-text Variants** list - the vendor types whatever labels apply (MIX, A, B, C, D, 1kg, Black, White, Red, Blue...). Each label becomes one clean row in the product view with direct **- / +** cart controls. Prices are optional and hidden by default (Settings -> Show Price).

---

## Features

| Area | What it does |
| --- | --- |
| Catalog L1 | Unlimited categories, 9:5 photo thumbnails |
| Catalog L2 | Unlimited subcategories, 1:1 square thumbnails |
| Catalog L3 | Products in 16:9; tap to open a left-right swipe gallery of the subcategory's photos |
| Product view | Photo fits ANY aspect ratio, double-tap to zoom, smooth left-right swiping; below the photo: flexible variant rows (custom labels) each with direct - / + cart controls - no separate Add to Cart button |
| Cart | Minimal checkout: Shop Name + City by default; Mobile / Address appear behind a "+" expand button; saves order locally with a full snapshot (photo, name, variant, qty) |
| Godown - Inventory (+) | Add product with photo (copied to private storage) and flexible variant labels; mark out-of-stock (removed from active catalog everywhere) or delete |
| Godown - Categories | Add/delete categories and subcategories |
| Godown - Edit Names & Photos | Rename categories/subcategories and replace thumbnails |
| Godown - Customer Orders | Date, customer, shop, city; tap for full packing view with large product photos; New -> Packed flow |
| Recently Deleted | 30-day recovery of accidentally deleted categories/subcategories/products (local + synced deletes) |
| Multi-device | Same vendor account on vendor's phone and shop staff's phone - no staff code. Orders taken outside appear for staff to pack |
| Subscription | `vendors/{uid}/account/main` with `isActive`, `expiryDate`, `maxDevices`, `plan` - renewals handled outside the app |
| Settings | **Show Price** toggle (OFF by default): when OFF, no price box while adding products and no prices in the product view, cart or orders - customers read prices from the photos |
| Share catalog link | Settings -> Share catalog link: a 24-hour customer web link (`<hosting>/c/<token>`, Firebase Hosting + Cloud Functions). Customers browse the catalog, build a cart and order with NO login; orders land in the Incoming tab. Server-computed totals, idempotent submit, per-IP / per-token rate limits, honeypot; links revocable anytime (Firestore stores only the token hash) |
| OTA updates | **GitHub flavor only**: CI builds + GitHub Release on a version tag -> the app checks by itself (on start, every ~12 min, on app resume), silently pre-downloads the APK and shows an Install prompt; local DB and private images survive. The **Play Store flavor has no install-packages permission and no self-update** (see Build flavors) |

## Project structure

```
lib/
  main.dart                     # entry, providers, auth gate
  app_theme.dart                # dark blue theme + money()
  models.dart                   # Category, Subcategory, Product, Cart/Order, Tombstone
  data/
    local_db.dart               # SQLite (offline-first store)
    image_store.dart            # private image storage + base64 sync copies
    sync_service.dart           # Firestore push/pull engine (2-way, LWW)
    update_service.dart         # in-app OTA update
  state/
    auth_provider.dart          # Firebase Google Sign-In (Google only)
    catalog_provider.dart       # categories/subcategories/products
    cart_provider.dart          # cart (local)
    orders_provider.dart        # orders (local-first, synced)
    settings_provider.dart      # local settings (SharedPreferences)
  screens/
    login_screen.dart
    subscription_gate.dart
    home_shell.dart             # 2 tabs
    catalog/                    # catalog_screen, product_detail_screen, cart_screen
    godown/                     # godown_screen, inventory, add_product,
                                # manage_categories, edit_names_thumbs,
                                # orders, order_detail, recently_deleted
    settings_screen.dart        # Show Price toggle (OFF by default)
  widgets/common.dart           # SyncedImage, ThumbCard, QtyStepper, badges...
android/                        # Gradle 8.4 / AGP 8.3 / minSdk 23 / targetSdk 36
.github/workflows/build_apk.yml # CI: github-flavor APK + GitHub Releases
.github/workflows/build_store.yml # CI: Play Store AAB artifact (no release)
firestore.rules                 # per-vendor security rules (+ shareLinks / inboundOrders)
storage.rules                    # published catalog thumbnails (public read, unguessable path)
functions/                      # Cloud Functions (Node 20): createShareLink, revokeShareLink,
                                 # getCatalog, submitOrder, cleanupRateLimits (+ jest tests)
customer-web/                   # hosted customer catalog (/c/<token>): catalog + cart + checkout
```

## Build flavors (Play Store vs sideload)

Both flavors share the same `applicationId` (`com.outlet.app`) so existing
vendors can update in place.

| Flavor | Command | Permissions | Self-update |
| --- | --- | --- | --- |
| `github` (sideload/OTA) | `flutter build apk --release --flavor github` | `REQUEST_INSTALL_PACKAGES` (from `src/github/AndroidManifest.xml`) | Yes, via GitHub Releases |
| `store` (Play) | `flutter build appbundle --release --flavor store --dart-define=STORE_BUILD=true` | No install-packages, no storage/media permissions | No (Play handles updates) |

`src/main/AndroidManifest.xml` strips the broad media/storage permissions
merged by `open_filex`; `image_picker` uses the Android Photo Picker and
needs none. The store build is verified in CI (`build_store.yml`) and fails
if `REQUEST_INSTALL_PACKAGES` leaks into the AAB.

## Account deletion and privacy

Settings → **Account aur data** contains the in-app **Account delete karo**
flow (re-verifies Google, deletes Firestore profile/catalog/orders/devices,
wipes local DB/photos/PIN, deletes the Firebase user) and the privacy policy
link. Policy text: [`docs/PRIVACY_POLICY.md`](docs/PRIVACY_POLICY.md).

## Firestore structure

```
vendors/{vendorId}/account/main     -> { isActive, expiryDate, maxDevices, plan, ... }
vendors/{vendorId}/devices/{id}     -> { platform, lastSeen }
vendors/{vendorId}/categories/{id}  -> { name, photoBase64, sortIndex, deleted, updatedAt }
vendors/{vendorId}/subcategories/{id}
vendors/{vendorId}/products/{id}    -> { name, rate, sizes[], variants[], photoBase64,
                                          stockOut, deleted, updatedAt }
vendors/{vendorId}/orders/{id}      -> { customerName, shopName, city, address, mobile,
                                          status, total, itemsCount, createdAt, updatedAt }
vendors/{vendorId}/orders/{id}/items/{n}  -> item snapshot with photoBase64
vendors/{vendorId}/shareLinks/{id}  -> { tokenHash (SHA-256 only!), salt, createdAt,
                                          expiresAt (=+24h), revokedAt, orderCount }
vendors/{vendorId}/inboundOrders/{id} -> { orderNumber, customerName, shopName, city,
                                          mobile, note, status ('new'), total,
                                          items[], createdAt, linkId }
shareRateLimits/{hashedKey}         -> { count, windowStart } (functions only)
app_config/version                  -> { latestVersionCode, latestVersionName,
                                          apkDownloadUrl, forceUpdate, releaseNotes }
```

Photos sync as downscaled JPEG (base64) inside the Firestore documents (max ~900px, quality ~72), so no Firebase Storage is needed. Product photos stay small enough to stay well under the 1 MB document limit.

## Setup (first time)

1. **Install Flutter 3.35.5** (the version pinned in both CI workflows) - https://docs.flutter.dev/get-started/install
2. **Create a Firebase project** at https://console.firebase.google.com
3. **Add an Android app** with package name exactly `com.outlet.app`, then download `google-services.json` and place it at `android/app/google-services.json`.
   > `google-services.json` is git-ignored (it contains the project API key). CI restores it from the `GOOGLE_SERVICES_JSON` repository secret. Replace it only if you switch to your own Firebase project.
4. In Firebase console enable **Authentication -> Email/Password**.
5. **Create a Firestore database** (production mode).
6. **Deploy the security rules**: paste the contents of `firestore.rules` into Firestore -> Rules (or run `firebase deploy --only firestore:rules` with the Firebase CLI).
7. Run the app:
   ```
   flutter pub get
   flutter run
   ```
8. Register a vendor account from the app (first account auto-creates a 30-day active trial under `vendors/{uid}/account/main`).

> If the Gradle wrapper jar is missing locally (it is fetched automatically in CI), open the project once in Android Studio or run `gradle wrapper --gradle-version 8.4` inside `android/`.

## Releasing with GitHub Actions

1. Push this project to a GitHub repository; make `main` the default branch.
2. Every push to `main` builds a release APK and publishes it under **Releases** (`v{version}-build{number}`).
3. Release signing (REQUIRED - build fails without it). The keystore is never committed; CI restores it from repository secrets:

   | Secret | Value |
   | --- | --- |
   | `KEYSTORE_BASE64` | base64 of the .jks file (`base64 -w0 outlet-release.jks`) |
   | `KEY_ALIAS` | `outlet` |
   | `KEY_PASSWORD` | key password |
   | `STORE_PASSWORD` | store password |

   If you ever need a fresh keystore:
   ```
   keytool -genkeypair -v -keystore outlet-release.jks -alias outlet -keyalg RSA -keysize 2048 -validity 9125 -storepass <STRONG-PASSWORD> -keypass <STRONG-PASSWORD> -dname "CN=OUTLET Release, O=your-org, C=IN"
   base64 -w0 outlet-release.jks   # value for KEYSTORE_BASE64
   ```

   **Security note:** the original release keystore was accidentally committed to this public repo and had to be retired (build 11+). Keep the keystore out of git - it is git-ignored (`android/key.properties`, `android/app/*.jks`). Local builds: place your `key.properties` + `.jks` in `android/app/`.

   A fifth secret is required since build 11: `GOOGLE_SERVICES_JSON` = base64 of `android/app/google-services.json` (`base64 -w0 android/app/google-services.json`). The Firebase config file (API key) is also git-ignored - keep your local copy in `android/app/`.

4. Keep the SAME keystore for every future build - Android then installs updates in place (no uninstall, data survives). Losing the keystore means one forced reinstall for all users.

## In-app OTA update flow

1. Bump `version:` in `pubspec.yaml` (e.g. `1.0.1+2` - the number after `+` is the version code).
2. Push to `main`; CI publishes the APK to GitHub Releases.
3. Copy the **raw download URL** of the released `app-release.apk`.
4. In Firestore, update `app_config/version`:

   ```
   latestVersionCode: 2
   latestVersionName: "1.0.1"
   apkDownloadUrl: "https://github.com/<you>/<repo>/releases/download/v1.0.1-build2/app-release.apk"
   forceUpdate: false
   releaseNotes: "New sizes support and faster sync"
   ```

5. Vendors get an in-app prompt (or a non-dismissible one when `forceUpdate: true`). The APK installs on top of the existing app - **no uninstall, no data loss** (SQLite database and private images are kept).

## Offline behaviour

- Browsing, order taking, packing, inventory edits - all work offline from SQLite.
- Orders and edits sync automatically when internet returns (2-minute loop + instant retry after each change).
- A cached login lets the app open offline; the same account on every device.
- Product photos are copied into `app_flutter/images/` inside the app's private internal storage, so deleting them from the phone gallery never affects the catalog.

## Notes

- Order flow is deliberately simple: **New -> Packed**.
- Deleting a category only hides its children - restoring the category brings everything back.
- Tombstones (Recently Deleted) auto-expire after 30 days and clean up their private image files.
- The subscription gate blocks the app when `isActive` is false or `expiryDate` has passed (offline users keep working; the check happens when online).


## Share catalog link (customer web ordering)

Vendors share a 24-hour link; customers order from a web catalog without any
login; accepted orders become normal orders.

```
Vendor app (Settings -> Share catalog link)
  -> createShareLink callable
       token = 128-bit crypto random          # raw token lives ONLY in the URL
       Firestore: vendors/{uid}/shareLinks/{id} { tokenHash (SHA-256), salt,
                                                    createdAt, expiresAt = +24h,
                                                    revokedAt, orderCount }
       thumbnails -> Storage share/{128-bit-salt}/{kind}_{docId}.jpg
                     (sharp, ~320px; storage.rules: public read, path unguessable)

Customer browser: https://<project>.web.app/c/<token>
  -> POST getCatalog   (token hash lookup, expiry + revoke check; 410 otherwise)
  -> cart + checkout   (name, shop, city, 10-digit mobile, note)
  -> POST submitOrder  (honeypot + per-IP / per-token rate limits, field
                        validation, total computed from the vendor's OWN
                        product rates, idempotency key -> one order per tap)
  -> vendors/{uid}/inboundOrders/{id} { status: 'new' }

Vendor app Incoming tab
  -> Accept: imported as a NORMAL local order (dedupe table guarantees the
             inbound order can never be imported twice) + status 'accepted'
  -> Reject: status 'rejected'
```

Security model:

- Firestore stores only the **SHA-256 hash** of the token - a database read
  can never resurrect a working link.
- `shareLinks` and `inboundOrders`: created by functions only; clients can
  read their own and flip inbound `status`/`handledAt` only (see
  `firestore.rules` + `rules-tests`).
- The customer catalog response contains **public fields only** - no
  photoBase64, no internal fields, no other vendors' data.
- Expired or revoked links return HTTP 410; the web app shows a clean
  "Link expired" page, never a raw error.
- **Storage lifecycle**: revoking a link deletes its `share/{salt}/`
  thumbnails IMMEDIATELY (best-effort); expired links are swept hourly by
  the `cleanupShareStorage` scheduled function (1h grace, idempotent
  `storageCleanedAt` marker) - no thumbnails outlive their link.

### Deploying the share-link feature (one-time setup)

1. **Blaze plan**: Cloud Functions require the pay-as-you-go plan. The
   workload is tiny (calls only when a link is used).
2. **Enable Storage** (Firebase console) and deploy its rules:
   ```
   firebase deploy --only storage
   ```
3. **Deploy the functions** (Node 20; installs deps from `functions/`):
   ```
   firebase deploy --only functions
   ```
4. **Deploy Hosting** (the customer catalog site):
   ```
   firebase deploy --only hosting
   ```
   Note the default domain (`https://<project-id>.web.app`) from the
   Firebase console -> Hosting.
5. **Fill the config (REQUIRED before release - CI enforces it)**:
   - `customer-web/firebase-config.js` - paste your project's function URLs.
   - `lib/config/build_config.dart` - the `shareCatalogBaseUrl` default is
     a **placeholder** (`https://YOUR_PROJECT_ID.web.app`) that shares
     DEAD links. A tagged (release) build FAILS while the URL is missing
     or still contains `YOUR_PROJECT_ID`: CI runs
     `tool/check_share_catalog_url.sh` and passes the value into the app
     via `--dart-define`.
   - Set it once as a GitHub repository secret
     (Settings -> Secrets and variables -> Actions):
     `SHARE_CATALOG_BASE_URL = https://<project-id>.web.app`
   - Local build without the secret:
     `flutter build apk --release --dart-define=SHARE_CATALOG_BASE_URL=https://<project-id>.web.app`
6. **Firestore TTL policy** (auto-cleanup of expired LINK DOCS - the REAL
   expiry check is in the function either way. The hourly
   `cleanupShareStorage` function deletes each expired link's Storage
   `share/{salt}/` folder with a 1h grace period, usually well before the
   TTL removes the doc; revoked links are deleted immediately at revoke
   time):
   ```
   gcloud firestore fields update expiresAt \
     --collection-group=shareLinks \
     --enable-ttl \
     --project=<project-id>
   ```
7. **TODO App Check**: once reCAPTCHA Enterprise is set up (App Check ->
   Web app), enable enforcement for `getCatalog` / `submitOrder`. Until
   then the honeypot + rate limits are the abuse protection.

### Tests

- `functions/`: `cd functions && npm install && npm test` (jest - tokens,
  validation, server totals, expiry, revoke, idempotency, rate limits,
  Storage cleanup: immediate deletion on revoke + hourly expired sweep).
- `rules-tests/`: `npm run test:emulator` (shareLinks / inboundOrders
  client-write denial, owner reads, status-only updates).
- `flutter test`: `incoming_accept_test.dart` (import + dedupe),
  `share_links_screen_test.dart` (create / revoke UI with a fake service).
- `bash tool/check_share_catalog_url.sh` - CI release gate for the
  Hosting URL (see step 5 above).
