import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:grphoto/src/cameras/domain/saved_camera.dart';
import 'package:grphoto/src/shared/storage/json_file.dart';

/// Paired cameras, the one used last first, persisted as `cameras.json`.
/// The first one is the camera the app connects to.
final class CameraStore extends ChangeNotifier {
  new _(this._file);

  static Future<CameraStore> load(Directory dataDir) async {
    final s = CameraStore._(JsonFile(File('${dataDir.path}/cameras.json')));
    final json = await s._file.read();
    final list = json?['cameras'];
    if (list is List<Object?>) {
      for (final e in list) {
        if (e is! Map<String, Object?>) continue;
        try {
          s._cameras.add(SavedCamera.fromJson(e));
        } on Object {
          // Skip entries written by an incompatible build.
        }
      }
    }
    return s;
  }

  final JsonFile _file;
  final List<SavedCamera> _cameras = [];

  List<SavedCamera> get cameras => List.unmodifiable(_cameras);
  SavedCamera? get current => _cameras.isEmpty ? null : _cameras.first;

  /// Adds [camera], replacing any entry with the same serial number (a
  /// re-pairing gives the camera a new bond and possibly a new device id).
  Future<void> add(SavedCamera camera) {
    _cameras
      ..removeWhere((c) => c.serial == camera.serial)
      ..insert(0, camera);
    return _save();
  }

  /// Makes [serial] the current camera by moving it to the front.
  Future<void> select(String serial) {
    final i = _cameras.indexWhere((c) => c.serial == serial);
    if (i <= 0) return Future.value();
    _cameras.insert(0, _cameras.removeAt(i));
    return _save();
  }

  Future<void> rename(String serial, String name) {
    final i = _cameras.indexWhere((c) => c.serial == serial);
    if (i < 0) return Future.value();
    _cameras[i] = _cameras[i].copyWith(name: name);
    return _save();
  }

  /// Updates the saved Wi-Fi SSID and passphrase of a Wi-Fi-only camera.
  Future<void> updateWifi(
    String serial, {
    required String ssid,
    required String passphrase,
  }) => _change(
    serial,
    (camera) => camera.copyWith(
      paired: camera.paired.withWifiCredentials(
        ssid: ssid.trim(),
        passphrase: passphrase,
      ),
    ),
  );

  Future<void> markWifiApproved(String serial) {
    final i = _cameras.indexWhere((c) => c.serial == serial);
    if (i < 0 || _cameras[i].wifiApproved) return Future.value();
    _cameras[i] = _cameras[i].copyWith(wifiApproved: true);
    return _save();
  }

  /// Keeps [serial]'s firmware version as the camera reported it on
  /// linking, so a firmware update shows everywhere the camera's
  /// identity does.
  Future<void> recordFirmware(String serial, String firmware) {
    final i = _cameras.indexWhere((c) => c.serial == serial);
    if (i < 0 || _cameras[i].firmware == firmware) return Future.value();
    _cameras[i] = _cameras[i].copyWith(
      paired: _cameras[i].paired.withFirmwareRevision(firmware),
    );
    return _save();
  }

  /// Turns live geotagging on or off for [serial]. Either way the camera's
  /// Store Location Info is to follow
  /// ([SavedCamera.storeLocationInfoPending]).
  Future<void> setLiveGeotagging(String serial, {required bool on}) => _change(
    serial,
    (camera) =>
        camera.copyWith(liveGeotagging: on, storeLocationInfoPending: () => on),
  );

  /// Turns background geotagging on or off for [serial].
  Future<void> setBackgroundGeotagging(String serial, {required bool on}) =>
      _change(
        serial,
        (camera) => camera.backgroundGeotagging == on
            ? camera
            : camera.copyWith(backgroundGeotagging: on),
      );

  /// Turns keeping [serial]'s clock on the phone's time on or off.
  Future<void> setSyncClock(String serial, {required bool on}) => _change(
    serial,
    (camera) =>
        camera.syncClock == on ? camera : camera.copyWith(syncClock: on),
  );

  /// The camera took the Store Location Info value [written]: nothing is
  /// waiting to be written any more, unless the user has flipped the
  /// switch the other way since.
  Future<void> storeLocationInfoWritten(
    String serial, {
    required bool written,
  }) => _change(
    serial,
    (camera) => camera.storeLocationInfoPending == written
        ? camera.copyWith(storeLocationInfoPending: () => null)
        : camera,
  );

  /// Saves [serial]'s camera as [change] makes it. Nothing is saved when
  /// the camera is not paired, or [change] returns it as it is.
  Future<void> _change(
    String serial,
    SavedCamera Function(SavedCamera camera) change,
  ) {
    final i = _cameras.indexWhere((c) => c.serial == serial);
    if (i < 0) return Future.value();
    final changed = change(_cameras[i]);
    if (identical(changed, _cameras[i])) return Future.value();
    _cameras[i] = changed;
    return _save();
  }

  Future<void> remove(String serial) {
    _cameras.removeWhere((c) => c.serial == serial);
    return _save();
  }

  /// Saves every camera after the writes already queued. The returned
  /// future fails when this write does (the failure also goes to the debug
  /// log); the next change writes every camera again.
  Future<void> _save() {
    notifyListeners();
    final snapshot = {
      'cameras': [for (final c in _cameras) c.toJson()],
    };
    return _file.save(() => snapshot);
  }
}
