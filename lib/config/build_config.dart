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
}
