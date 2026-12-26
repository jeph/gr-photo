import 'package:flutter/foundation.dart';
import 'package:grphoto/src/cameras/domain/camera_repository.dart';
import 'package:grphoto/src/cameras/domain/saved_camera.dart';

/// Paired cameras, the one used last first: that is the one the app
/// connects to.
final class CameraStore extends ChangeNotifier {
  new _(this._repository, this._cameras);

  static Future<CameraStore> load(CameraRepository repository) async =>
      CameraStore._(repository, [...await repository.load()]);

  final CameraRepository _repository;
  final List<SavedCamera> _cameras;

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

  Future<void> recordFirmware(String serial, String firmware) {
    final i = _cameras.indexWhere((c) => c.serial == serial);
    if (i < 0 || _cameras[i].firmware == firmware) return Future.value();
    _cameras[i] = _cameras[i].copyWith(
      paired: _cameras[i].paired.withFirmwareRevision(firmware),
    );
    return _save();
  }

  /// Either way the camera's Store Location Info is to follow
  /// ([SavedCamera.storeLocationInfoPending]).
  Future<void> setLiveGeotagging(String serial, {required bool on}) => _change(
    serial,
    (camera) =>
        camera.copyWith(liveGeotagging: on, storeLocationInfoPending: () => on),
  );

  Future<void> setBackgroundGeotagging(String serial, {required bool on}) =>
      _change(
        serial,
        (camera) => camera.backgroundGeotagging == on
            ? camera
            : camera.copyWith(backgroundGeotagging: on),
      );

  Future<void> setSyncClock(String serial, {required bool on}) => _change(
    serial,
    (camera) =>
        camera.syncClock == on ? camera : camera.copyWith(syncClock: on),
  );

  /// The camera took the Store Location Info value [written]: nothing is
  /// pending any more, unless the user has flipped the switch since.
  Future<void> storeLocationInfoWritten(
    String serial, {
    required bool written,
  }) => _change(
    serial,
    (camera) => camera.storeLocationInfoPending == written
        ? camera.copyWith(storeLocationInfoPending: () => null)
        : camera,
  );

  /// Saves nothing when the camera is not paired, or [change] returns it as
  /// it is.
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

  /// Fails when this write does; the next change writes every camera again.
  Future<void> _save() {
    notifyListeners();
    return _repository.save(cameras);
  }
}
