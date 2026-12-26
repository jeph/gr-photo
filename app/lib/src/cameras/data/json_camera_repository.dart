import 'dart:io';

import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/src/cameras/domain/camera_repository.dart';
import 'package:grphoto/src/cameras/domain/saved_camera.dart';
import 'package:grphoto/src/shared/storage/json_file.dart';

/// The paired cameras in `cameras.json` in the app data directory.
final class JsonCameraRepository implements CameraRepository {
  new(Directory dataDir)
    : _file = JsonFile(File('${dataDir.path}/cameras.json'));

  final JsonFile _file;

  @override
  Future<List<SavedCamera>> load() async {
    final cameras = <SavedCamera>[];
    final json = await _file.read();
    final list = json?['cameras'];
    if (list is List<Object?>) {
      for (final e in list) {
        if (e is! Map<String, Object?>) continue;
        try {
          cameras.add(savedCameraFromJson(e));
        } on Object {
          // Skip entries written by an incompatible build.
        }
      }
    }
    return cameras;
  }

  @override
  Future<void> save(List<SavedCamera> cameras) {
    final snapshot = {
      'cameras': [for (final c in cameras) _toJson(c)],
    };
    return _file.save(() => snapshot);
  }
}

/// Reads an entry of `cameras.json`. The geotagging fields are missing from
/// files written before GR Photo had geotagging, and take their defaults
/// then.
SavedCamera savedCameraFromJson(Map<String, Object?> json) {
  final pending = json['storeLocationInfoPending'];
  return SavedCamera(
    paired: GrPairedCamera.fromJson(json['paired']! as Map<String, Object?>),
    name: json['name']! as String,
    pairedAt: DateTime.parse(json['pairedAt']! as String),
    wifiApproved: json['wifiApproved'] == true,
    liveGeotagging: json['liveGeotagging'] == true,
    backgroundGeotagging: json['backgroundGeotagging'] == true,
    syncClock: json['syncClock'] != false,
    storeLocationInfoPending: pending is bool ? pending : null,
  );
}

Map<String, Object?> _toJson(SavedCamera camera) => {
  'paired': camera.paired.toJson(),
  'name': camera.name,
  'pairedAt': camera.pairedAt.toUtc().toIso8601String(),
  if (camera.wifiApproved) 'wifiApproved': true,
  if (camera.liveGeotagging) 'liveGeotagging': true,
  if (camera.backgroundGeotagging) 'backgroundGeotagging': true,
  if (!camera.syncClock) 'syncClock': false,
  'storeLocationInfoPending': ?camera.storeLocationInfoPending,
};
