# Dependency audit — 5 December 2026

## What was run

```bash
flutter --version        # Flutter 3.35.5 (pinned in CI)
flutter pub get          # pubspec.lock regenerated and committed
flutter pub outdated
python3 tool/audit_dependencies.py   # OSV querybatch for all 132 locked packages
```

## Result

- **OSV advisories: 0** across all 132 packages in `pubspec.lock`
  (direct + transitive, Pub ecosystem).
- `flutter pub outdated` reports 24 dependencies constrained below the
  latest resolvable version. Most are transitive packages held back by the
  Firebase 3.x line (`firebase_core` 3.x, `firebase_auth` 5.x,
  `cloud_firestore` 5.x). Upgrading those is a **major** Firebase migration
  (4.x / 6.x), not a patch bump, and is deliberately deferred until it can
  be tested on a real device.
- No payment SDK is present: `razorpay_flutter` was removed in this change.

## Direct dependencies (resolved)

| Package | Resolved | Resolvable | Latest | Notes |
| --- | --- | --- | --- | --- |
| firebase_core | 3.15.2 | 5.1.0 | 5.2.0 | major migration |
| firebase_auth | 5.7.0 | 7.0.1 | 7.1.0 | major migration |
| cloud_firestore | 5.6.12 | 7.1.0 | 7.2.0 | major migration |
| firebase_crashlytics | 4.3.10 | 6.0.1 | 6.1.0 | major migration |
| firebase_remote_config | 5.5.0 | 7.0.1 | 7.1.0 | major migration |
| firebase_app_check | 0.3.2+10 | 0.5.1 | 0.5.2 | pinned for firebase_core 3.x |
| google_sign_in | 7.1.0 | 7.2.0 | 7.2.0 | 7.1 API used deliberately |
| image_picker | 1.2.2 | 1.2.2 | 1.2.4 | latest needs newer Flutter |
| intl | 0.19.0 | 0.20.3 | 0.20.3 | held by Flutter localizations |
| crypto | 3.0.8 | 3.0.8 | 3.0.8 | PIN hashing |
| pdf | 3.12.0 | 3.12.0 | 3.13.1 | order PDF sharing |
| printing | 5.14.3 | 5.14.3 | 5.15.1 | order PDF sharing |
| image | 4.8.0 (override) | — | 4.13.1 | 4.11.0 uses a Dart 3.10 API |

## Build-blocking finding (fixed)

`image` 4.11.0 (pulled transitively by `pdf`/`printing`) calls
`ZLibDecoder.decodeLazy`, which does not exist in the Dart 3.9.2 shipped
with Flutter 3.35.5, even though the package claims `sdk: ^3.0.0`. A debug
APK build failed in `compileFlutterBuildStoreDebug`. `pubspec.yaml` now pins
`image: 4.8.0` under `dependency_overrides` (pdf/printing accept
`>=4.1.0`), and the build succeeds.

## Policy

1. CI uses **Flutter 3.35.5** (pinned in both workflows). A Flutter upgrade
   is a deliberate, tested change.
2. `pubspec.lock` is committed for the app. `flutter pub get` must not
   silently move a build.
3. Run `python3 tool/audit_dependencies.py` before every release. A
   non-zero exit means an advisory exists and must be triaged before
   shipping. The GitHub APK workflow runs this automatically.
4. Prefer patch/minor upgrades. Major Firebase upgrades get their own
   branch, real-device test pass and rules-emulator run.
