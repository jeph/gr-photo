import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/src/cameras/domain/camera_store.dart';
import 'package:grphoto/src/cameras/domain/saved_camera.dart';

/// The camera just [paired], to be saved in [cameras]. One known already
/// keeps the name the user gave it and what they chose for it.
SavedCamera savedCameraFor(GrPairedCamera paired, CameraStore cameras) {
  final existing = cameras.cameras
      .where((c) => c.serial == paired.serialNumber)
      .firstOrNull;
  return SavedCamera(
    paired: paired,
    name: existing?.name ?? SavedCamera.defaultName(paired),
    pairedAt: DateTime.now(),
    liveGeotagging: existing?.liveGeotagging ?? false,
    backgroundGeotagging: existing?.backgroundGeotagging ?? false,
    syncClock: existing?.syncClock ?? true,
    storeLocationInfoPending: existing?.storeLocationInfoPending,
  );
}
