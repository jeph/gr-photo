import 'package:gr_camera/gr_camera.dart';

/// Where the phone has been, for as long as positions are kept.
///
/// Its calls run one after the other, in the order they were made.
abstract interface class LocationHistory {
  /// Adds [fixes], in any order. A position older than the kept time is
  /// left out, and so is one that repeats the position added just before
  /// it. Never throws: positions that cannot be stored are lost.
  Future<void> add(Iterable<LocationFix> fixes);

  /// The recorded position nearest in time to [capturedAt], whether the
  /// phone took it before or after; positions are compared by the time
  /// they were taken, not by when they were added. Null when the history
  /// has none for a photo taken then:
  ///
  /// - a photo taken more than the kept time ago gets none;
  /// - a photo with no position at or before it takes the next one only
  ///   when that came within 10 minutes of it.
  ///
  /// Never throws: positions that cannot be read count as missing.
  Future<LocationFix?> nearest(DateTime capturedAt);

  /// Deletes every recorded position. Throws when some of them could not
  /// be deleted; the history still holds those then.
  Future<void> clear();

  /// No position is recorded, or every one has run out.
  Future<bool> get isEmpty;
}
