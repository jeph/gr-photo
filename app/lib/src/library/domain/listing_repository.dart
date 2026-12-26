import 'package:gr_camera/gr_camera.dart';

/// Keeps each camera's last listing on the phone, so the Library shows it
/// at once and offline.
abstract interface class ListingRepository {
  /// The listing kept for [serial]'s camera; null when there is none or it
  /// cannot be read.
  Future<CachedListing?> read(String serial);

  /// Replaces the listing kept for [serial]'s camera, all of it or nothing.
  /// Fails when it could not be written.
  Future<void> write(String serial, CachedListing listing);
}
