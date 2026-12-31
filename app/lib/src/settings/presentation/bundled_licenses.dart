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
  (['Sparkle'], 'assets/sparkle-license.txt', only: {TargetPlatform.macOS}),
  (['Unsplash'], 'assets/photo-credits.txt', only: null),
];

/// The entries of [licenseFiles] for this platform, for
/// `LicenseRegistry.addLicense`.
Stream<LicenseEntry> bundledLicenses() async* {
  for (final (names, file, :only) in licenseFiles) {
    if (only != null && !only.contains(defaultTargetPlatform)) continue;
    yield LicenseEntryWithLineBreaks(names, await rootBundle.loadString(file));
  }
  yield* _mapLibreNotices();
}

/// What MapLibre's native library is made of. Its package registers these
/// itself, but 0.5.0 ships them with CRLF line ends, which its own parser
/// throws on: [readableLicenses].
Stream<LicenseEntry> _mapLibreNotices() async* {
  final notices = await rootBundle.loadString(
    'packages/maplibre_native/assets/notices/NOTICES',
  );
  final entries = notices.replaceAll('\r\n', '\n').split('\n${'-' * 80}\n');
  for (final entry in entries) {
    final end = entry.indexOf('\n\n');
    yield LicenseEntryWithLineBreaks(
      entry.substring(0, end).split('\n'),
      entry.substring(end + 2),
    );
  }
}

/// Every license but those a package can't read. One such package would
/// otherwise end the list where it is.
Stream<LicenseEntry> readableLicenses() => LicenseRegistry.licenses.handleError(
  (Object error) => debugPrint('Licenses left out: $error'),
  test: (error) => error is FormatException,
);
