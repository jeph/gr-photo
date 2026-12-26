import 'package:gr_camera/gr_camera.dart';

/// Something the phone still has to allow before a location mode can run.
enum GeotagNeed {
  /// Location is off for the whole phone.
  phoneLocation,

  /// GR Photo may not locate the phone.
  permission,

  /// Only approximate location is allowed, which is kilometres off.
  precise,

  /// Location is allowed while GR Photo is in use, not at all times.
  always;

  LocationSettingsPage get settingsPage => switch (this) {
    phoneLocation => LocationSettingsPage.phone,
    permission || precise || always => LocationSettingsPage.app,
  };
}
