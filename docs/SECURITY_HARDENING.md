# Security hardening notes

## Firebase App Check

Code: `lib/data/app_check_service.dart`, called from `main.dart` right after
Firebase init. Dependency: `firebase_app_check: ^0.3.1+4` (last line compatible
with `firebase_core 3.x`).

### Which provider works for which build? (updated 6 Dec 2026)

**Play Integrity does NOT work** for apps installed outside Google Play —
attestation fails because the install was not initiated by Play. The Flutter
plugin exposes only `debug`, `playIntegrity` (and deprecated `safetyNet`);
there is no custom provider API in Dart. A custom App Check provider would
need BOTH of these and **neither exists yet**:

1. A Kotlin `AppCheckProvider` + `AppCheckProviderFactory` registered
   natively in the Android project (there is NO method channel today —
   `MainActivity.kt` is empty and `app_check_custom` was removed);
2. Your own HTTPS attestation endpoint that verifies the device and mints
   tokens with the Firebase Admin SDK (`appCheck().createToken(...)`),
   configured as the custom provider in the Firebase console.

Decision taken until that work is done — **App Check is disabled in
sideloaded builds** (`AppCheckService.init()` activates nothing for the
github flavor):

| Build | App Check |
|---|---|
| Store flavor (`--dart-define=STORE_BUILD=true`) | Play Integrity, active |
| Debug builds / testers | Debug provider, active |
| GitHub flavor release (sideloaded) | **INACTIVE — nothing activated** |

### Enforcement: keep it OFF while sideloaded builds cannot attest

Enforcement is a **Firebase console setting**, never set by app code.

1. **Enforcement stays OFF for Firestore / Auth / Functions / Storage until
   the custom provider (native + endpoint) is implemented and deployed.**
   With App Check inactive on the sideloaded build, enforcement ON would
   403 every request from every sideloaded vendor — local SQLite keeps the
   app usable but cloud sync would stall for all of them.
2. Register a **debug token** (Console → App Check → Manage debug tokens)
   for every tester device running a debug build.
3. Watch App Check metrics: store-flavor installs should show verified
   Play Integrity traffic; sideloaded installs show up as unverified.
   Do NOT "fix" that by turning enforcement on — it is expected until the
   custom provider exists.
4. Only after the custom provider ships can enforcement be enabled **one
   service at a time**, lowest-risk first: Storage / Functions → Firestore
   → Auth last, with a monitoring window between steps.
5. Never enable enforcement for debug builds / debug-provider tokens.

Offline-first caveat (applies once enforcement is ever turned ON): a
Firestore request with an expired/missing App Check token is rejected.
Local SQLite data keeps the app usable, `SyncService` retries with a fresh
token, and `setTokenAutoRefreshEnabled(true)` keeps tokens warm.

## Manual steps (NOT performed in this repo — do these in the console)

1. **Restrict the Firebase API key.** Google Cloud Console → APIs & Services
   → Credentials → the Android API key in `google-services.json` →
   Application restrictions = *Android apps*, add the app package id and the
   **current** release SHA-1; API restrictions = only the APIs used
   (Firestore, Auth, Remote Config, Crashlytics, App Check, Storage). Remove
   any unrestricted duplicate key. Keep a separate restricted dev key if
   needed.
2. **Confirm the retired signing key's SHA is gone.** Firebase Console →
   Project settings → General → your Android app → *SHA certificate
   fingerprints*: delete the old fingerprint, keep only the current release
   SHA (and Play App Signing SHA if applicable). Re-download
   `google-services.json` and update the `GOOGLE_SERVICES_JSON` CI secret.
   Stale SHAs let an APK signed with the retired key impersonate the app.
3. **Delete stale branches containing `google-services.json`.** As of
   6 Dec 2026 exactly ONE branch tip still carries the file:
   `feature/flexible-variants-checkout-settings` — delete it in
   GitHub → Branches (or `git push origin --delete
   feature/flexible-variants-checkout-settings`). Deleting a branch does
   NOT purge history, though: the same file also sits in `main`'s own
   history (commits `b55adca` "Initial commit" and `524f83a` "Add real
   Firebase config"), and open/merged PRs keep deleted-branch commits
   reachable. The definitive fix is restricting/rotating the API key —
   see step 1.
4. **Disable Email/Password if unused.** Firebase Console → Authentication →
   Sign-in method → Email/Password → Disable. Google Sign-In stays enabled.
   Note: Firestore rules now require `email_verified == true` for catalog and
   order writes; Google accounts satisfy this by definition.
