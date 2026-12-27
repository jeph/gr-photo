import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const Set<TargetPlatform> _phones = {
  TargetPlatform.android,
  TargetPlatform.iOS,
};

/// The licenses of what GR Photo ships besides its Dart and Flutter packages,
/// which Flutter lists by itself. Each is the names Settings › About ›
/// Licenses shows, the bundled file that holds their text and, for what only
/// some platforms ship, those platforms: `pubspec.yaml` leaves the file out of
/// the others.
@visibleForTesting
const List<(List<String>, String, {Set<TargetPlatform>? only})> licenseFiles = [
  (['Inter'], 'assets/fonts/Inter-OFL.txt', only: null),
  (['JetBrains Mono'], 'assets/fonts/JetBrainsMono-OFL.txt', only: null),
  (
    [
      'AndroidX',
      'Gson',
      'Guava',
      'JetBrains annotations',
      'JSpecify',
      'Kotlin',
      'Kotlin coroutines',
      'MapLibre Gestures',
      'MapLibre Java',
      'Media3',
      'OkHttp',
      'Okio',
      'ReLinker',
      'Timber',
    ],
    'assets/android-libraries.txt',
    only: {TargetPlatform.android},
  ),
  (['MapLibre Native'], 'assets/map/maplibre-native.txt', only: _phones),
  (
    ['MapLibre Native'],
    'assets/map/maplibre-ios.txt',
    only: {TargetPlatform.iOS},
  ),
  (['OpenFreeMap'], 'assets/map/map-credits.txt', only: _phones),
  (['Unsplash'], 'assets/photo-credits.txt', only: null),
];

/// The entries of [licenseFiles] for this platform, for
/// `LicenseRegistry.addLicense`.
Stream<LicenseEntry> bundledLicenses() async* {
  for (final (names, file, :only) in licenseFiles) {
    if (only != null && !only.contains(defaultTargetPlatform)) continue;
    yield LicenseEntryWithLineBreaks(names, await rootBundle.loadString(file));
  }
}
