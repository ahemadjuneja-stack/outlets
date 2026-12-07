# OUTLET — Privacy Policy

**Last updated:** 7 December 2026
**App:** OUTLET (`com.outlet.app`)
**Contact:** ahemadjuneja@gmail.com

OUTLET is an offline-first catalog, order-taking and godown-packing app for
vendors. This policy explains what data the app collects, why, who processes
it, and how you can delete it.

## 1. Data you enter in the app

| Data | Why it is used |
| --- | --- |
| Outlet / business name, city, phone number | Shown in the app and to the vendor's own account; used by support and by the vendor's distributor/admin to identify the shop. |
| Product catalog: names, rates, variants, quantities, photos, categories | The core feature — the vendor's own catalog, stored on the phone and synced to the vendor's own cloud space. |
| Orders: customer name, shop name, city, address, mobile number, note, ordered items and quantities | The vendor takes orders from their customers. This data belongs to the vendor's business. |
| Cart contents | Local only, until the vendor places the order. |

The app does **not** collect the device's contacts, SMS, call log, precise
location, or files other than the photos the vendor explicitly picks.

## 2. Account and sign-in data

Sign-in uses **Google Sign-In** through Firebase Authentication. When you
sign in, Google provides your name, email address and profile photo URL to
the app. OUTLET stores the email address with the vendor account so the
vendor (and the vendor's distributor/admin) can identify the account. A
separate one-per-email trial eligibility record is described in section 7.

Authentication is processed by Google and Firebase. See:
- Google Privacy Policy: https://policies.google.com/privacy
- Firebase Privacy and Security: https://firebase.google.com/support/privacy

## 3. Cloud storage and sync

Catalog, orders and the vendor profile are synced to **Cloud Firestore**
(Google Firebase) under a per-vendor path. Data is protected by Firebase
security rules so one vendor cannot read another vendor's data. Photos are
stored on the device; a compressed copy may be uploaded for sync.

## 4. Crash and diagnostic data

The app uses **Firebase Crashlytics** to receive crash reports and error
diagnostics (app version, device model, operating system, stack trace, and a
feature tag such as `sync` or `ota`). Crash reports are used only to find and
fix bugs. They are not used for advertising or sold to anyone.

## 5. What we never do

- No advertising SDKs and no sale of personal data.
- No access to contacts, SMS, call logs or precise location.
- No background reading of your photo gallery: the app opens the Android
  photo picker only when you tap "add/replace photo".

## 6. Retention

- Data stays in the vendor's cloud space while the account exists.
- Orders are kept for 30 days in the app's history and are then cleaned up
  on the device; synced cloud copies remain until the account is deleted.
- Crash reports are retained by Firebase Crashlytics for up to 90 days.
- When an account is deleted, the app removes the vendor's cloud documents
  and local database/photos, then deletes the Firebase Authentication user.
- Shared catalog links do NOT expire: a vendor's link stays valid until
  they revoke or replace it; the catalog photos published for the link are
  deleted from storage as soon as the link is revoked. Orders placed
  through links stay with the vendor's order history.

## 6a. Customer orders via shared catalog links

Vendors can share a web catalog link with their customers. When a customer
places an order through such a link, the following applies:

- The customer does **not** need an account or login.
- The customer enters only their **name, shop name, city, mobile number**
  (10-digit) and an optional **order note**. These details are transmitted
  to the vendor together with the ordered items and the server-computed
  total, and are stored under the vendor's account as part of their order
  history.
- Customers see only that vendor's public catalog (photos, names, prices,
  variants, stock state). Cost prices, purchase data, vendor notes and any
  other vendor's data are never exposed.
- The link itself contains a random token and does **not** expire - it
  works until the vendor revokes it (or replaces it with a new link), and
  can be revoked at any time.
- Web requests are rate-limited per IP and per link; only hashed IP values
  are used for the counters, never the raw address.

## 7. Delete your account and data (in-app)

1. Open **Settings** (gear icon) → **Account & data**.
2. Tap **Delete account**.
3. Confirm. The app re-verifies your Google account, deletes the vendor's
   Firestore documents (profile, catalog, orders and line items, devices),
   wipes the local database and photos, and deletes the Firebase login.

If you cannot open the app, email **ahemadjuneja@gmail.com** from the Google
account used to sign in and ask for deletion. Requests are handled within 30
days.

Deleting the account is permanent. Orders and catalog data cannot be
recovered afterwards. A later Google sign-in creates a brand-new account.

### Trial eligibility record (why it is kept after deletion)

Each Google email can receive the free 30-day trial only **once**. To
enforce this, a small record `trialClaims/{email address}` (login email,
Firebase account id, creation date) is kept in Firebase. This record is
**not deleted when the account is deleted** - it survives so that the same
email cannot claim a second free trial (or get an admin block lifted) by
deleting the account and signing in again. It contains only the login
email, the account id and the claim date - no business or order data. To
have it reviewed or removed, email **ahemadjuneja@gmail.com** from the
Google account it belongs to.

## 8. Children

OUTLET is a business tool and is not directed to children under 13.

## 9. Changes

If this policy changes materially, the "Last updated" date above changes and
the new policy is published at the same URL. Continued use after a change
means you accept the updated policy.
