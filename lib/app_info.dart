/// App identity constants.
///
/// [appVersion] and [appBuild] must mirror `pubspec.yaml`'s `version:` field
/// (`<appVersion>+<appBuild>`) — the update checker compares [appVersion]
/// against GitHub release tags, so a lagging value re-offers the release the
/// user is already running. `test/update/app_info_test.dart` enforces the
/// lockstep.
class AppInfo {
  AppInfo._();

  static const String appName = 'SnipSnap';
  // Gene - Oct, 24, 2026: Bumped appVersion and appBuild to 1.0.5+4 for PDF export release.
  // static const String appVersion = '1.0.4';
  // static const String appBuild = '3';
  // static const String appVersion = '1.0.5';
  // static const String appBuild = '4';
  // Gene - Oct, 31, 2026: Bumped appVersion and appBuild to 1.0.6+5 for release.
  // static const String appVersion = '1.0.6';
  // static const String appBuild = '5';
  // Gene - Nov, 13, 2026: Bumped appVersion and appBuild to 1.0.7+6 in lockstep with pubspec.yaml.
  // static const String appVersion = '1.0.7';
  // static const String appBuild = '6';
  // Gene - Nov, 22, 2026: Bumped appVersion and appBuild to 1.0.8+7 in lockstep with pubspec.yaml.
  // Gene - Nov, 23, 2026: Bumped appVersion and appBuild to 1.0.9+8 in lockstep with pubspec.yaml.
  // Gene - Nov, 25, 2026: Bumped appVersion and appBuild to 1.0.10+9 in lockstep with pubspec.yaml.
  // Gene - Nov, 27, 2026: Bumped appVersion and appBuild to 1.0.11+10 in lockstep with pubspec.yaml.
  // Gene - Dec, 01, 2026: Bumped appVersion and appBuild to 1.0.12+11 in lockstep with pubspec.yaml.
  // Gene - Dec, 02, 2026: Bumped appVersion and appBuild to 1.0.13+12 in lockstep with pubspec.yaml.
  // Gene - Dec, 2, 2026: bump appVersion and appBuild to 1.0.14+13 in lockstep with pubspec.yaml
  // Gene - Dec, 2, 2026: bump appVersion and appBuild to 1.0.15+14 in lockstep with pubspec.yaml
  // Gene - Dec, 7, 2026: bump appVersion and appBuild to 1.0.16+15 in lockstep with pubspec.yaml
  // Gene - Dec, 8, 2026: bump appVersion and appBuild to 1.0.17+16 in lockstep with pubspec.yaml
  // Gene - Dec, 16, 2026: bump appVersion and appBuild to 1.0.18+17 in lockstep with pubspec.yaml
  // Gene - Dec, 20, 2026: bump appVersion and appBuild to 1.0.19+18 in lockstep with pubspec.yaml
  // Gene - Dec, 29, 2026: bump appVersion and appBuild to 1.0.20+19 in lockstep with pubspec.yaml
  // static const String appVersion = '1.0.8';
  // static const String appBuild = '7';
  // static const String appVersion = '1.0.9';
  // static const String appBuild = '8';
  // static const String appVersion = '1.0.10';
  // static const String appBuild = '9';
  // static const String appVersion = '1.0.11';
  // static const String appBuild = '10';
  // static const String appVersion = '1.0.12';
  // static const String appBuild = '11';
  // static const String appVersion = '1.0.13';
  // static const String appBuild = '12';
  // static const String appVersion = '1.0.14';
  // static const String appBuild = '13';
  // static const String appVersion = '1.0.15';
  // static const String appBuild = '14';
  // static const String appVersion = '1.0.16';
  // static const String appBuild = '15';
  // static const String appVersion = '1.0.17';
  // static const String appBuild = '16';
  // static const String appVersion = '1.0.18';
  // static const String appBuild = '17';
  // static const String appVersion = '1.0.19';
  // static const String appBuild = '18';
  static const String appVersion = '1.0.20';
  static const String appBuild = '19';

  // Gene - Oct, 14, 2026: Added Microsoft Store build flag. Store builds are
  // compiled with `--dart-define=SNIPSNAP_STORE=true` (see msix_config in
  // pubspec.yaml). Microsoft Store policy 10.2.4 / 10.8 forbids apps from
  // downloading or installing updates outside the Store, so the GitHub
  // Releases updater is disabled when this is true.
  static const bool isStoreBuild = bool.fromEnvironment('SNIPSNAP_STORE');
}
