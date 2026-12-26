import 'package:gr_camera/gr_camera.dart';

/// Words the phone's notice of live geotagging in the app's language. It
/// is asked with the app not on screen too.
abstract interface class GeotagNoticeText {
  /// The language the words are in now, as a locale name. When it changes,
  /// the phone needs a new notice.
  String get language;

  /// What the phone shows while live geotagging runs for the camera with
  /// serial number [serial], in the [language] of this moment.
  LocationRunNotice notice({
    required String serial,
    required String cameraName,
    required GeotagStatus status,
  });
}
