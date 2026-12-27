import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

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
      'Guava',
      'JetBrains annotations',
      'JSpecify',
      'Kotlin',
      'Kotlin coroutines',
      'Media3',
      'OkHttp',
      'Okio',
      'ReLinker',
    ],
    'assets/android-libraries.txt',
    only: {TargetPlatform.android},
  ),
  (['OpenFreeMap'], 'assets/map/map-credits.txt', only: null),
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
