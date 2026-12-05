# Security hardening notes

## Firebase App Check

Code: `lib/data/app_check_service.dart`, called from `main.dart` right after
Firebase init. Dependency: `firebase_app_check: ^0.3.1+4` (last line compatible
with `firebase_core 3.x`).

### Which provider works for a sideloaded APK?

**Play Integrity does NOT work** for apps installed outside Google Play —
attestation fails because the install was not initiated by Play. The Flutter
plugin exposes only `debug`, `playIntegrity` (and deprecated `safetyNet`);
there is no reCAPTCHA/custom provider API in Dart. For a standalone APK the
correct provider is a **custom App Check provider**: your own HTTPS
attestation endpoint mints tokens with the Firebase Admin SDK
(`appCheck().createToken(...)`), and the Firebase console is configured with
that URL. `AppCheckService` calls a native method channel
`app_check_custom/activate` for this; the Kotlin side must implement it with
the Firebase App Check Android SDK.

Build flags:

```bash
--dart-define=APP_CHECK_PROVIDER=debug          # local / testers
--dart-define=APP_CHECK_PROVIDER=custom         # sideloaded release (native channel)
--dart-define=APP_CHECK_PROVIDER=playIntegrity  # only for Play-distributed builds
```

### Enforce WITHOUT locking out existing users

Enforcement is a **Firebase console setting**, never set by app code.

1. Ship the app with App Check activated and **enforcement OFF**. The app
   keeps working even if attestation fails.
2. Register a **debug token** (Console → App Check → Manage debug tokens)
   for every tester device running a debug build.
3. Watch App Check metrics for 24–72 h: verified vs unverified request
   breakdown, and the Crashlytics `feature: app-check` logs. Confirm real
   sideloaded phones are getting tokens from the custom provider.
4. Enable enforcement **one service at a time**, lowest-risk first:
   Storage / Functions → Firestore → Auth last. Leave a monitoring window
   between each step; roll back a single service's enforcement if unverified
   traffic appears.
5. Never enable enforcement for debug builds / debug-provider tokens.

Offline-first caveat: once enforcement is ON, a Firestore request with an
expired/missing App Check token is rejected. Local SQLite data keeps the app
usable, `SyncService` retries with a fresh token, and
`setTokenAutoRefreshEnabled(true)` keeps tokens warm. Make sure the custom
provider endpoint itself is reachable and fast; otherwise offline-to-online
sync will stall until it recovers.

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
3. **Delete stale branches containing `google-services.json`.** Check with
   `git branch -r` and `git grep --all-match google-services.json $(git for-each-ref --format='%(refname)' refs/remotes)`,
   then delete the branches in GitHub → Branches. The file is git-ignored
   going forward; old history/PR refs still need manual cleanup.
4. **Disable Email/Password if unused.** Firebase Console → Authentication →
   Sign-in method → Email/Password → Disable. Google Sign-In stays enabled.
   Note: Firestore rules now require `email_verified == true` for catalog and
   order writes; Google accounts satisfy this by definition.
