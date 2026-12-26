import 'package:flutter/foundation.dart';

@immutable
final class AppInfo {
  const new({required this.clientName, required this.version});

  /// Written to the camera's Paired Devices list during pairing.
  final String clientName;

  /// As the App Store and the releases list it (`0.0.N`, from
  /// `flutter build --build-name`).
  final String version;
}
