import 'package:flutter/foundation.dart';

/// What the running app calls itself.
@immutable
final class AppInfo {
  const new({required this.clientName, required this.version});

  /// Written to the camera's Paired Devices list during pairing.
  final String clientName;

  /// GR Photo's version as the App Store and the releases list it
  /// (`0.0.N`, from `flutter build --build-name`), shown at the bottom of
  /// Settings.
  final String version;
}
