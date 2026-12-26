import 'package:gr_camera/gr_camera.dart';

/// In every case but [written] the file is as it was.
enum PhotoLocationOutcome {
  written,

  /// The camera wrote one.
  alreadyLocated,

  /// Not a file that can take a location: a movie, a JPEG without EXIF or
  /// with no room left in its EXIF segment, a BigTIFF.
  unsupported,

  /// The file could not be read or written, or does not hold together as a
  /// JPEG or TIFF (something in it points outside it, or it was cut short).
  failed,
}

/// When and where a photo on the phone was taken, as its file says.
abstract interface class PhotoLocation {
  /// The capture time in the file at [path] (the camera's local time, no
  /// zone), as a local DateTime in the phone's current zone; null when the
  /// file has none or is not a JPEG or DNG. Never throws.
  Future<DateTime?> readCaptureTime(String path);

  /// Writes [fix] into the file at [path], unless it has a location
  /// already. The file is as it was whatever the outcome but
  /// [PhotoLocationOutcome.written]. Never throws.
  Future<PhotoLocationOutcome> writeLocation(String path, LocationFix fix);
}
