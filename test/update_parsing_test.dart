import 'package:flutter_test/flutter_test.dart';

import 'package:outlet/data/update_service.dart';

/// The OTA pipeline's release-side logic, locked down by tests so a
/// rename of the CI tag format or of the APK asset names can never
/// silently kill in-app updates again:
///   - tag format:      v<version>-build<number>  (CI enforces the
///                      build<N> part matches pubspec.yaml's build)
///   - APK assets:      outlet-v<build>-arm64.apk (preferred) and
///                      outlet-v<build>-full.apk (universal fallback)
///   - precedence:      a stale Remote Config force-update value must
///                      never hide a newer GitHub release
void main() {
  AppUpdate rc(int code) => AppUpdate(
        versionCode: code,
        versionName: 'v$code',
        apkUrl: 'https://firebase/rc-$code.apk',
        forceUpdate: true,
        releaseNotes: '',
      );

  AppUpdate gh(int code) => AppUpdate(
        versionCode: code,
        versionName: 'OUTLET build $code',
        apkUrl: 'https://github.com/gh-$code.apk',
        forceUpdate: false,
        releaseNotes: '',
      );

  group('parseGitHubRelease - tag v<version>-build<number>', () {
    test('parses the real CI tag format and prefers the arm64 APK', () {
      final u = UpdateService.parseGitHubRelease({
        'tag_name': 'v1.0.29-build3003',
        'name': 'OUTLET v1.0.29 (build 3003)',
        'body': 'Fixes and improvements.',
        'assets': [
          {
            'name': 'outlet-v3003-full.apk',
            'browser_download_url': 'https://github.com/full.apk',
          },
          {
            'name': 'outlet-v3003-arm64.apk',
            'browser_download_url': 'https://github.com/arm64.apk',
          },
        ],
      });
      expect(u, isNotNull);
      expect(u!.versionCode, 3003);
      // arm64 asset wins even when listed AFTER the universal one.
      expect(u.apkUrl, 'https://github.com/arm64.apk');
      expect(u.versionName, 'OUTLET v1.0.29 (build 3003)');
      expect(u.releaseNotes, 'Fixes and improvements.');
      expect(u.forceUpdate, isFalse);
    });

    test('falls back to the universal APK when arm64 is missing', () {
      final u = UpdateService.parseGitHubRelease({
        'tag_name': 'v1.0.28-build3002',
        'assets': [
          {
            'name': 'outlet-v3002-full.apk',
            'browser_download_url': 'https://github.com/full.apk',
          },
        ],
      });
      expect(u, isNotNull);
      expect(u!.versionCode, 3002);
      expect(u.apkUrl, 'https://github.com/full.apk');
    });

    test('ignores a tag without a build number (no update, no crash)', () {
      final u = UpdateService.parseGitHubRelease({
        'tag_name': 'release/1.0.29',
        'assets': [
          {
            'name': 'outlet-v3003-arm64.apk',
            'browser_download_url': 'https://github.com/arm64.apk',
          },
        ],
      });
      expect(u, isNull);
    });

    test('ignores a release without any APK asset', () {
      final u = UpdateService.parseGitHubRelease({
        'tag_name': 'v1.0.29-build3003',
        'assets': [
          {
            'name': 'outlet-v3003-arm64.apk.txt',
            'browser_download_url': 'https://github.com/notes.txt',
          },
        ],
      });
      expect(u, isNull);
    });

    test('ignores APK assets that carry no download URL', () {
      final u = UpdateService.parseGitHubRelease({
        'tag_name': 'v1.0.29-build3003',
        'assets': [
          {'name': 'outlet-v3003-arm64.apk', 'browser_download_url': ''},
        ],
      });
      expect(u, isNull);
    });

    test('trims the internal "OTA note:" section out of release notes', () {
      final u = UpdateService.parseGitHubRelease({
        'tag_name': 'v1.0.29-build3003',
        'body': 'Public notes.\n\nOTA note: internal bookkeeping',
        'assets': [
          {
            'name': 'outlet-v3003-arm64.apk',
            'browser_download_url': 'https://github.com/arm64.apk',
          },
        ],
      });
      expect(u!.releaseNotes, 'Public notes.');
    });

    test('empty / malformed release payloads never throw', () {
      expect(UpdateService.parseGitHubRelease({}), isNull);
      expect(UpdateService.parseGitHubRelease({'assets': 'not-a-list'}),
          isNull);
    });
  });

  group('pickUpdate - Remote Config vs GitHub precedence', () {
    test('GitHub release wins when Remote Config is stale', () {
      // THE bug this guards: a stale Remote Config value used to
      // short-circuit fetchLatest before GitHub was ever read, hiding
      // newer releases from everyone.
      final picked = UpdateService.pickUpdate(rc(2999), gh(3003));
      expect(picked!.versionCode, 3003);
      expect(picked.apkUrl, 'https://github.com/gh-3003.apk');
    });

    test('Remote Config wins only when STRICTLY newer (emergency push)',
        () {
      final picked = UpdateService.pickUpdate(rc(3005), gh(3003));
      expect(picked!.versionCode, 3005);
      expect(picked.forceUpdate, isTrue);
    });

    test('GitHub wins a tie (the CI release is authoritative)', () {
      final picked = UpdateService.pickUpdate(rc(3003), gh(3003));
      expect(picked!.apkUrl, 'https://github.com/gh-3003.apk');
    });

    test('GitHub alone is returned when Remote Config is unset', () {
      final picked = UpdateService.pickUpdate(null, gh(3003));
      expect(picked!.versionCode, 3003);
    });

    test('Remote Config alone is returned when GitHub has nothing', () {
      // e.g. GitHub API rate-limited / offline while the admin force
      // gate is set - the emergency update must still go out.
      final picked = UpdateService.pickUpdate(rc(3005), null);
      expect(picked!.versionCode, 3005);
      expect(picked.forceUpdate, isTrue);
    });

    test('both empty -> null (no update anywhere)', () {
      expect(UpdateService.pickUpdate(null, null), isNull);
    });
  });
}
