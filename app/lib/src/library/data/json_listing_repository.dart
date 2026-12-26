import 'dart:io';

import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/src/library/domain/listing_repository.dart';

/// [ListingRepository] in `<cacheDir>/<serial>/library.json`, beside the
/// images and movies the camera layer caches for the camera.
final class JsonListingRepository implements ListingRepository {
  const new(this._cacheDir);

  final Directory _cacheDir;

  @override
  Future<CachedListing?> read(String serial) =>
      readCachedListing(_cacheDir, serial);

  @override
  Future<void> write(String serial, CachedListing listing) =>
      writeCachedListing(_cacheDir, serial, listing);
}
