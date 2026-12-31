import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:gr_camera/src/platform/inert.dart' show InertBleTransport;
import 'package:gr_fake_camera/gr_fake_camera.dart';
import 'package:gr_protocol/gr_protocol.dart'
    show GrHttpClient, WifiNetworkControl, WifiSecurity;
import 'package:grphoto/src/app/app.dart';
import 'package:grphoto/src/app/app_models.dart';
import 'package:grphoto/src/app/app_services.dart';
import 'package:grphoto/src/cameras/data/json_camera_repository.dart';
import 'package:grphoto/src/cameras/domain/camera_store.dart';
import 'package:grphoto/src/cameras/domain/saved_camera.dart';
import 'package:grphoto/src/debug_log/domain/trace_relay.dart';
import 'package:grphoto/src/shared/window/desktop_layout.dart';
import 'package:grphoto/src/shared/window/window_pose.dart';
import 'package:material_ui/material_ui.dart';

import 'test_app.dart';

/// Minimal valid 1x1 JPEG for synthetic thumbnails and live view frames.
final Uint8List _tinyJpeg = Uint8List.fromList([
  0xFF,
  0xD8,
  0xFF,
  0xE0,
  0x00,
  0x10,
  0x4A,
  0x46,
  0x49,
  0x46,
  0x00,
  0x01,
  0x01,
  0x00,
  0x00,
  0x01,
  0x00,
  0x01,
  0x00,
  0x00,
  0xFF,
  0xDB,
  0x00,
  0x43,
  0x00,
  0x08,
  0x06,
  0x06,
  0x07,
  0x06,
  0x05,
  0x08,
  0x07,
  0x07,
  0x07,
  0x09,
  0x09,
  0x08,
  0x0A,
  0x0C,
  0x14,
  0x0D,
  0x0C,
  0x0B,
  0x0B,
  0x0C,
  0x19,
  0x12,
  0x13,
  0x0F,
  0x14,
  0x1D,
  0x1A,
  0x1F,
  0x1E,
  0x1D,
  0x1A,
  0x1C,
  0x1C,
  0x20,
  0x24,
  0x2E,
  0x27,
  0x20,
  0x22,
  0x2C,
  0x23,
  0x1C,
  0x1C,
  0x28,
  0x37,
  0x29,
  0x2C,
  0x30,
  0x31,
  0x34,
  0x34,
  0x34,
  0x1F,
  0x27,
  0x39,
  0x3D,
  0x38,
  0x32,
  0x3C,
  0x2E,
  0x33,
  0x34,
  0x32,
  0xFF,
  0xC0,
  0x00,
  0x0B,
  0x08,
  0x00,
  0x01,
  0x00,
  0x01,
  0x01,
  0x01,
  0x11,
  0x00,
  0xFF,
  0xC4,
  0x00,
  0x1F,
  0x00,
  0x00,
  0x01,
  0x05,
  0x01,
  0x01,
  0x01,
  0x01,
  0x01,
  0x01,
  0x00,
  0x00,
  0x00,
  0x00,
  0x00,
  0x00,
  0x00,
  0x00,
  0x01,
  0x02,
  0x03,
  0x04,
  0x05,
  0x06,
  0x07,
  0x08,
  0x09,
  0x0A,
  0x0B,
  0xFF,
  0xDA,
  0x00,
  0x08,
  0x01,
  0x01,
  0x00,
  0x00,
  0x3F,
  0x00,
  0x7B,
  0x94,
  0x11,
  0x00,
  0x00,
  0x00,
  0xFF,
  0xD9,
]);

/// Lightweight loopback HTTP server mimicking Ricoh GR II firmware 3.00 for
/// widget tests.
final class MockGr2Server {
  new _(this._server);

  final HttpServer _server;
  String model = 'RICOH GR II';
  String firmwareVersion = '03.00';
  String serialNo = '1234567';
  String ssid = 'RICOH_005301';
  bool rejectRequests = false;
  int finishCalls = 0;

  /// Whether the camera refuses to be turned off.
  bool refusesPowerOff = false;
  int shootCalls = 0;
  int focusLockCalls = 0;
  int focusUnlockCalls = 0;
  int imgCtrlCalls = 0;
  String wbMode = 'auto';
  String effect = 'efc_positiveFilm';
  String av = '2.8';
  final List<String> datetimeUpdates = [];
  final List<HttpResponse> _openDisplay = [];

  Uri get uri => Uri.parse('http://127.0.0.1:${_server.port}');

  static Future<MockGr2Server> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final mock = MockGr2Server._(server);
    unawaited(mock._serve());
    return mock;
  }

  Future<void> _serve() async {
    await for (final req in _server) {
      if (rejectRequests) {
        req.response.statusCode = HttpStatus.serviceUnavailable;
        await req.response.close();
        continue;
      }
      final path = req.uri.path;
      if (path == '/v1/props') {
        req.response
          ..headers.contentType = ContentType.json
          ..write(
            jsonEncode({
              'errCode': 200,
              'errMsg': 'OK',
              'model': model,
              'firmwareVersion': firmwareVersion,
              'serialNo': serialNo,
              'battery': 60,
              'ssid': ssid,
              'key': '5E005301',
              'storages': [
                {
                  'name': 'sd1',
                  'equipped': true,
                  'writable': true,
                  'available': true,
                  'active': true,
                  'remain': 412,
                },
                {
                  'name': 'in',
                  'equipped': true,
                  'writable': true,
                  'available': true,
                  'active': false,
                  'remain': 4,
                },
              ],
              'exposureMode': 'AV',
              'av': av,
              'avList': ['2.8', '3.2', '4.0', '5.6'],
              'tv': '1.250',
              'tvList': ['1.250'],
              'sv': 'auto',
              'svList': ['auto', '200', '400'],
              'xv': '0.0',
              'xvList': ['-0.3', '0.0', '+0.3'],
              'meteringMode': 'multi',
              'meteringModeList': ['multi', 'center', 'spot'],
              'effect': effect,
              'effectList': ['off', 'col_bright', 'efc_positiveFilm'],
              'WBMode': wbMode,
              'WBModeList': ['auto', 'daylight', 'cloud', 'cte'],
              'state': 'idle',
            }),
          );
        await req.response.close();
        continue;
      }
      if (path == '/v1/ping') {
        req.response
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({'errCode': 200, 'errMsg': 'OK'}));
        await req.response.close();
        continue;
      }
      if (path == '/v1/params/device' && req.method == 'PUT') {
        final body = await utf8.decodeStream(req);
        datetimeUpdates.add(body);
        req.response
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({'errCode': 200, 'errMsg': 'OK'}));
        await req.response.close();
        continue;
      }
      if (path == '/v1/params/camera' && req.method == 'PUT') {
        final body = await utf8.decodeStream(req);
        final params = Uri.splitQueryString(body);
        if (params['WBMode'] case final v?) wbMode = v;
        if (params['effect'] case final v?) effect = v;
        if (params['av'] case final v?) av = v;
        req.response
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({'errCode': 200, 'errMsg': 'OK'}));
        await req.response.close();
        continue;
      }
      if (path == '/v1/photos') {
        req.response
          ..headers.contentType = ContentType.json
          ..write(
            jsonEncode({
              'errCode': 200,
              'errMsg': 'OK',
              'dirs': [
                {
                  'name': '100RICOH',
                  'files': ['R0000001.JPG'],
                },
              ],
            }),
          );
        await req.response.close();
        continue;
      }
      if (path.endsWith('/imgctrl')) {
        imgCtrlCalls++;
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
        continue;
      }
      if (path.endsWith('/info')) {
        req.response
          ..headers.contentType = ContentType.json
          ..write(
            jsonEncode({
              'errCode': 200,
              'errMsg': 'OK',
              'dir': '100RICOH',
              'file': 'R0000001.JPG',
              'datetime': '2026-12-02T09:41:00',
              'orientation': 1,
              'size': 2048000,
            }),
          );
        await req.response.close();
        continue;
      }
      if (path.startsWith('/v1/photos/100RICOH/')) {
        req.response
          ..headers.contentType = ContentType('image', 'jpeg')
          ..add(_tinyJpeg);
        await req.response.close();
        continue;
      }
      if (path == '/v1/liveview') {
        req.response.bufferOutput = false;
        req.response.headers.set(
          HttpHeaders.contentTypeHeader,
          'multipart/x-mixed-replace; boundary=frame',
        );
        req.response.add(
          utf8.encode(
            '--frame\r\nContent-Type: image/jpeg\r\n'
            'Content-Length: ${_tinyJpeg.length}\r\n\r\n',
          ),
        );
        req.response.add(_tinyJpeg);
        req.response.add(utf8.encode('\r\n--frame\r\n'));
        await req.response.flush();
        _openDisplay.add(req.response);
        continue;
      }
      if (path == '/v1/lens/focus/lock') {
        focusLockCalls++;
        req.response
          ..headers.contentType = ContentType.json
          ..write(
            jsonEncode({
              'errCode': 200,
              'errMsg': 'OK',
              'focused': true,
              'focusLocked': true,
            }),
          );
        await req.response.close();
        continue;
      }
      if (path == '/v1/lens/focus/unlock') {
        focusUnlockCalls++;
        req.response
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({'errCode': 200, 'errMsg': 'OK'}));
        await req.response.close();
        continue;
      }
      if (path == '/v1/camera/shoot') {
        shootCalls++;
        req.response
          ..headers.contentType = ContentType.json
          ..write(
            jsonEncode({'errCode': 200, 'errMsg': 'OK', 'focused': true}),
          );
        await req.response.close();
        continue;
      }
      if (path == '/v1/device/finish') {
        finishCalls++;
        req.response
          ..statusCode = refusesPowerOff
              ? HttpStatus.preconditionFailed
              : HttpStatus.ok
          ..headers.contentType = ContentType.json
          ..write(
            jsonEncode(
              refusesPowerOff
                  ? {'errCode': 412, 'errMsg': 'Precondition Failed'}
                  : {'errCode': 200, 'errMsg': 'OK'},
            ),
          );
        await req.response.close();
        continue;
      }
      if (path == '/v1/changes') {
        final ws = await WebSocketTransformer.upgrade(req);
        unawaited(ws.drain<void>());
        continue;
      }
      req.response.statusCode = HttpStatus.notFound;
      await req.response.close();
    }
  }

  Future<void> close() async {
    for (final r in _openDisplay) {
      try {
        await r.close();
      } on Object {
        // Ignore already-closed display streams.
      }
    }
    _openDisplay.clear();
    await _server.close(force: true);
  }
}

/// The Wi-Fi of a device that joins whatever network it is told to, unless
/// there is an [error].
final class Gr2Wifi implements WifiNetworkControl {
  final List<String> joins = [];
  Exception? error;

  /// The next joins wait for it.
  Completer<void>? hold;
  String? _ssid;

  bool get joined => _ssid != null;

  @override
  Future<void> join({
    required String ssid,
    required String passphrase,
    required WifiSecurity security,
    required Duration timeout,
    bool approved = false,
  }) async {
    joins.add(ssid);
    await hold?.future;
    if (error case final error?) throw error;
    _ssid = ssid;
  }

  @override
  Future<void> leave() async => _ssid = null;

  @override
  Future<String?> currentSsid() async => _ssid;

  @override
  Stream<void> get lost => const Stream.empty();
}

/// The app on a phone or a Mac beside a GR II that a [MockGr2Server] plays.
final class Gr2TestApp {
  new({
    required this.server,
    required this.models,
    required this.wifi,
    required this.desktopWindow,
    required this.location,
    required this.root,
    required this._network,
  });

  final MockGr2Server server;
  final AppModels models;
  final Gr2Wifi wifi;

  /// The Mac's window in a test run with [onMac]; null on a phone.
  final RecordingDesktopWindow? desktopWindow;
  final FakePhoneLocation location;
  final Directory root;
  final StreamController<ComputerNetwork> _network;

  /// What the Mac's connections do from now on.
  void reportNetwork(ComputerNetwork network) => _network.add(network);

  /// [window] is that of a Mac, in a test run with [onMac]; without another
  /// connection unless [staysOnline].
  static Future<Gr2TestApp> create(
    WidgetTester tester, {
    bool saveGr2 = false,
    Size window = const Size(1280, 800),
    bool staysOnline = false,
  }) async {
    if (usesDesktopLayout) {
      setWindowSize(tester, window);
    } else {
      tester.view
        ..physicalSize = const Size(1170, 2532)
        ..devicePixelRatio = 3;
      addTearDown(tester.view.reset);
    }
    return (await tester.runAsync(() async {
      HttpOverrides.global = null;
      final server = await MockGr2Server.start();
      final root = await Directory.systemTemp.createTemp('grphoto_gr2_test_');
      final data = await Directory('${root.path}/data').create();
      final cache = await Directory('${root.path}/cache').create();
      final debugLogDir = Directory('${data.path}/debug-log');
      if (saveGr2) {
        const paired = GrPairedCamera(
          deviceId: '',
          serialNumber: '1234567',
          modelName: 'RICOH GR II',
          firmwareRevision: '03.00',
          wifiSsid: 'RICOH_005301',
          wifiPassphrase: '5E005301',
        );
        final store = await CameraStore.load(JsonCameraRepository(data));
        await store.add(
          SavedCamera(
            paired: paired,
            name: SavedCamera.defaultName(paired),
            pairedAt: DateTime(2026, 12, 2, 9, 41),
            wifiApproved: true,
          ),
        );
      }
      final trace = TraceRelay();
      final location = FakePhoneLocation();
      final wifi = Gr2Wifi();
      final network = StreamController<ComputerNetwork>();
      if (usesDesktopLayout) {
        network.add(ComputerNetwork(staysOnline: staysOnline));
      }
      final desktopWindow = usesDesktopLayout ? RecordingDesktopWindow() : null;
      final services = AppServices(
        windowPose: ValueNotifier(WindowPose.none),
        desktopWindow: desktopWindow,
        camera: GrCameraEnvironment(
          ble: const InertBleTransport(),
          wifi: wifi,
          trace: trace.call,
          location: location,
          cameraHost: server.uri.host,
          httpFactory: (host, trace) =>
              GrHttpClient(host, port: server.uri.port, trace: trace),
          sessionOptions: const GrSessionOptions(
            verifyTimeout: Duration(milliseconds: 250),
            verifyProbeTimeout: Duration(milliseconds: 100),
          ),
          computerNetworkChanges: network.stream,
        ),
        trace: trace,
        media: RecordingMediaSaver(),
        background: RecordingBackgroundDownloads(),
        cameraWifi: RecordingCameraWifiService(),
        clientName: 'GR Photo',
        appVersion: '0.0.21',
        dataDir: data,
        cacheDir: cache,
        debugLogDir: debugLogDir,
      );
      final models = await AppModels.load(services);
      return Gr2TestApp(
        server: server,
        models: models,
        wifi: wifi,
        desktopWindow: desktopWindow,
        location: location,
        root: root,
        network: network,
      );
    }))!;
  }

  Future<void> pumpApp(WidgetTester tester) async {
    await tester.pumpWidget(GrPhotoApp(models: models));
    await tester.pump();
  }

  Future<void> dispose(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    var closed = false;
    unawaited(models.connection.disconnect().whenComplete(() => closed = true));
    await pumpUntil(tester, () => closed, reason: 'session close');
    var flushed = false;
    unawaited(
      Future.wait([models.library.model.flush(), models.library.engine.flush()])
          .whenComplete(() => flushed = true),
    );
    await pumpUntil(tester, () => flushed, reason: 'library flush');
    models.library.dispose();
    models.idle.dispose();
    models.geotag.dispose();
    models.connection.dispose();
    await tester.runAsync(server.close);
    await tester.runAsync(location.close);
    await tester.pump(const Duration(minutes: 2));
    var logClosed = false;
    unawaited(models.debugLog.close().whenComplete(() => logClosed = true));
    await pumpUntil(tester, () => logClosed, reason: 'debug log close');
    await tester.runAsync(() async {
      try {
        if (root.existsSync()) await root.delete(recursive: true);
      } on FileSystemException {
        // Temp dir cleanup best-effort.
      }
    });
  }
}
