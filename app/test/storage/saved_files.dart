import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:gr_fake_camera/gr_fake_camera.dart';
import 'package:grphoto/src/app/app_models.dart';
import 'package:grphoto/src/app/app_services.dart';
import 'package:grphoto/src/debug_log/domain/trace_relay.dart';

import '../support/test_app.dart'
    show
        FakePhoneOs,
        RecordingBackgroundDownloads,
        RecordingCameraWifiService,
        RecordingMediaSaver;

/// The phone's folders for GR Photo, holding the files a released version
/// left there. A test writes them, starts the app on them ([start]) and
/// reads what the app makes of them, then what it writes back.
///
/// Every name, key and value is written out in the tests rather than taken
/// from the app's code: files like these are on users' phones, so a change
/// to the code that needs a change to them loses data.
final class SavedFiles {
  new _(this._root);

  /// Empty folders, deleted when the test ends.
  static Future<SavedFiles> create() async {
    final root = await Directory.systemTemp.createTemp('grphoto_saved_');
    addTearDown(() => root.delete(recursive: true));
    final files = SavedFiles._(root);
    await files.data.create();
    await files.cache.create();
    return files;
  }

  final Directory _root;

  /// The app's data folder (`AppServices.dataDir`).
  Directory get data => Directory('${_root.path}/data');

  /// The app's cache folder (`AppServices.cacheDir`).
  Directory get cache => Directory('${_root.path}/cache');

  /// The file at [path] below the phone's folders, such as
  /// `data/cameras.json`.
  File file(String path) => File('${_root.path}/$path');

  Future<void> writeText(String path, String text) async {
    await file(path).parent.create(recursive: true);
    await file(path).writeAsString(text);
  }

  Future<void> writeJson(String path, Object? value) =>
      writeText(path, jsonEncode(value));

  /// The JSON in the file at [path].
  Future<Object?> readJson(String path) async =>
      jsonDecode(await file(path).readAsString());

  /// Every file with its bytes, by its path below the phone's folders.
  Map<String, List<int>> contents() => {
    for (final entry in _root.listSync(recursive: true))
      if (entry is File)
        entry.path.substring(_root.path.length + 1): entry.readAsBytesSync(),
  };

  /// Starts the app on these files, as `main` does, with [camera] around.
  /// It is closed when the test ends, unless the test closes it before.
  Future<StartedApp> start({
    FakeCameraConfig camera = const FakeCameraConfig(),
    FakeMediaSource? media,
  }) async {
    // flutter_test answers every request with 400; the simulated camera
    // serves real HTTP on loopback.
    HttpOverrides.global = null;
    final simulated = FakeGrCamera(
      config: camera,
      media: media ?? syntheticMedia(),
    );
    await simulated.startHttp();
    final location = FakePhoneLocation();
    final trace = TraceRelay();
    final saver = RecordingMediaSaver();
    final models = await AppModels.load(
      AppServices(
        camera: GrCameraEnvironment(
          ble: simulated.transport,
          wifi: simulated.wifi,
          trace: trace.call,
          httpFactory: simulated.httpClient,
          location: location,
          forgetLeftoverWifi: FakePhoneOs().forgetLeftovers,
        ),
        trace: trace,
        media: saver,
        background: RecordingBackgroundDownloads(),
        cameraWifi: RecordingCameraWifiService(),
        clientName: 'GR Photo',
        appVersion: '1.2.3',
        dataDir: data,
        cacheDir: cache,
        debugLogDir: Directory('${data.path}/debug-log'),
      ),
    );
    final app = StartedApp._(models, simulated, saver, location);
    addTearDown(app.close);
    await models.downloads.ready;
    await models.library.model.switched;
    return app;
  }
}

/// The app running on [SavedFiles].
final class StartedApp {
  new _(this.models, this._camera, this.media, this.location);

  final AppModels models;
  final FakeGrCamera _camera;

  /// Where downloads are saved to.
  final RecordingMediaSaver media;
  final FakePhoneLocation location;
  bool _closed = false;

  /// Waits until everything changed so far is on disk.
  Future<void> flush() async {
    await models.settings.flush();
    await models.looks.flush();
    await models.downloads.flush();
    await models.library.model.flush();
    await models.debugLog.flush();
  }

  /// Ends the app, with everything it changed on disk.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await models.connection.disconnect();
    await flush();
    models.library.dispose();
    models.idle.dispose();
    models.geotag.dispose();
    models.connection.dispose();
    await _camera.close();
    await location.close();
    await models.debugLog.close();
  }
}

/// Polls [condition] in real time.
Future<void> until(bool Function() condition, {required String reason}) async {
  final watch = Stopwatch()..start();
  while (!condition()) {
    if (watch.elapsed > const Duration(seconds: 10)) {
      fail('Timed out waiting for $reason');
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}
