/// Compile-time distribution channel.
///
/// Two Android flavors are built from the same code:
///   - `github` (default): sideload / GitHub Releases build. Includes the
///     REQUEST_INSTALL_PACKAGES permission and the in-app self-update
///     (UpdateService reads GitHub Releases and opens the APK installer).
///   - `store`: Play Store build. The install-packages permission is NOT
///     merged into the manifest and the self-update is compiled out.
///
/// Build the store flavor with:
///   flutter build appbundle --release --flavor store \
///     --dart-define=STORE_BUILD=true
class BuildConfig {
  BuildConfig._();

  /// True only for the Play Store flavor (`--dart-define=STORE_BUILD=true`).
  static const bool storeBuild = bool.fromEnvironment('STORE_BUILD');

  /// The in-app OTA updater is NEVER active in a store build: Play policy
  /// forbids apps from installing APKs outside the store, and the build
  /// does not even request REQUEST_INSTALL_PACKAGES.
  static const bool otaEnabled = !storeBuild;

  /// Firebase Hosting base URL of the customer catalog site (the
  /// /c/<token> share links). After the first `firebase deploy
  /// --only hosting` this is your project's default domain, e.g.
  /// 'https://outlet-xxxxx.web.app' (find it in the Firebase console:
  /// Hosting). All flavors share the same site.
  ///
  /// IMPORTANT - the default below is a PLACEHOLDER that shares dead
  /// links. Before ANY release: set the SHARE_CATALOG_BASE_URL secret
  /// (or pass --dart-define=SHARE_CATALOG_BASE_URL=...). CI runs
  /// tool/check_share_catalog_url.sh and FAILS a tagged release build
  /// while the URL is missing or still contains YOUR_PROJECT_ID.
  static const String shareCatalogBaseUrl =
      String.fromEnvironment('SHARE_CATALOG_BASE_URL',
          defaultValue: 'https://YOUR_PROJECT_ID.web.app');
}
