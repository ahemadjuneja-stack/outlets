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
firestore.rules                 # per-vendor security rules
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
