import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:gr_fake_camera/gr_fake_camera.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/app/app.dart';
import 'package:grphoto/src/app/app_models.dart';
import 'package:grphoto/src/app/app_services.dart';
import 'package:grphoto/src/cameras/data/json_camera_repository.dart';
import 'package:grphoto/src/cameras/domain/camera_store.dart';
import 'package:grphoto/src/cameras/domain/saved_camera.dart';
import 'package:grphoto/src/connection/domain/connection_status.dart';
import 'package:grphoto/src/debug_log/domain/trace_relay.dart';
import 'package:grphoto/src/shared/window/window_pose.dart';
import 'package:grphoto/src/shoot/presentation/shoot_format.dart';
import 'package:material_ui/material_ui.dart';

import '../support/test_app.dart';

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
final class _MockGr2Server {
  new _(this._server);

  final HttpServer _server;
  String model = 'RICOH GR II';
  String firmwareVersion = '03.00';
  String serialNo = '1234567';
  String ssid = 'RICOH_005301';
  bool rejectRequests = false;
  int finishCalls = 0;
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

  static Future<_MockGr2Server> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final mock = _MockGr2Server._(server);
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
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({'errCode': 200, 'errMsg': 'OK'}));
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

final class _Gr2TestHarness {
  new({
    required this.server,
    required this.models,
    required this.location,
    required this.root,
  });

  final _MockGr2Server server;
  final AppModels models;
  final FakePhoneLocation location;
  final Directory root;

  static Future<_Gr2TestHarness> create(
    WidgetTester tester, {
    bool saveGr2 = false,
  }) async {
    tester.view
      ..physicalSize = const Size(1170, 2532)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    return (await tester.runAsync(() async {
      HttpOverrides.global = null;
      final server = await _MockGr2Server.start();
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
      final services = AppServices(
        windowPose: ValueNotifier(WindowPose.none),
        camera: GrCameraEnvironment.directHttp(
          uri: server.uri,
          trace: trace.call,
          location: location,
          sessionOptions: const GrSessionOptions(
            verifyTimeout: Duration(milliseconds: 250),
            verifyProbeTimeout: Duration(milliseconds: 100),
          ),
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
      return _Gr2TestHarness(
        server: server,
        models: models,
        location: location,
        root: root,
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

void main() {
  testWidgets(
    'Welcome shows GR II experimental chip and full Wi-Fi setup adds GR II',
    (tester) async {
      final h = await _Gr2TestHarness.create(tester);
      try {
        await h.pumpApp(tester);
        await pumpUntilFound(tester, find.byKey(const Key('cameras-welcome')));

        // Welcome screen lists GR II with an Experimental pill.
        expect(find.text('GR II'), findsOneWidget);
        expect(find.byKey(const Key('experimental-badge')), findsOneWidget);

        // Step 1: Add a camera shows Ricoh GR II even with Bluetooth off.
        await tapWhenReady(tester, find.byKey(const Key('cameras-add')));
        await pumpUntilFound(tester, find.byKey(const Key('pairing-find')));
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byKey(const Key('pairing-add-gr2')), findsOneWidget);

        // Step 2: Turn on camera Wi-Fi.
        await tester.ensureVisible(find.byKey(const Key('pairing-add-gr2')));
        await tester.pump();
        await tapWhenReady(tester, find.byKey(const Key('pairing-add-gr2')));
        await pumpUntilFound(
          tester,
          find.byKey(const Key('wifi-setup-turn-on')),
        );
        await tester.pump(const Duration(milliseconds: 400));
        await tapWhenReady(tester, find.byKey(const Key('wifi-setup-next')));

        // Step 3: Enter SSID & password and verify against /v1/props.
        await pumpUntilFound(
          tester,
          find.byKey(const Key('wifi-setup-credentials')),
        );
        await tester.enterText(
          find.byKey(const Key('wifi-setup-ssid')),
          'RICOH_005301',
        );
        await tester.enterText(
          find.byKey(const Key('wifi-setup-password')),
          '5E005301',
        );
        await tester.pump();
        await tapWhenReady(tester, find.byKey(const Key('wifi-setup-connect')));

        // Step 4: Added summary confirms serial, firmware, SSID and badge.
        await pumpUntilFound(tester, find.byKey(const Key('wifi-setup-done')));
        expect(find.textContaining('1234567'), findsOneWidget);
        expect(find.textContaining('03.00'), findsOneWidget);
        expect(find.textContaining('RICOH_005301'), findsOneWidget);

        // Done returns to Cameras screen with the saved GR II card.
        await tapWhenReady(
          tester,
          find.byKey(const Key('wifi-setup-done-button')),
        );
        await pumpUntilFound(tester, find.byKey(const Key('camera-card')));
        expect(h.models.cameras.current?.isWifiOnly, isTrue);
        expect(h.models.cameras.current?.isExperimental, isTrue);
      } finally {
        await h.dispose(tester);
      }
    },
  );

  testWidgets(
    'Wi-Fi setup reports a wrong model, old firmware and a failed save',
    (tester) async {
      final h = await _Gr2TestHarness.create(tester);
      try {
        await h.pumpApp(tester);
        await pumpUntilFound(tester, find.byKey(const Key('cameras-welcome')));
        await tapWhenReady(tester, find.byKey(const Key('cameras-add')));
        await pumpUntilFound(tester, find.byKey(const Key('pairing-add-gr2')));
        await tester.pump(const Duration(milliseconds: 400));
        await tester.ensureVisible(find.byKey(const Key('pairing-add-gr2')));
        await tester.pump();
        await tapWhenReady(tester, find.byKey(const Key('pairing-add-gr2')));
        await pumpUntilFound(tester, find.byKey(const Key('wifi-setup-next')));
        await tester.pump(const Duration(milliseconds: 400));
        await tapWhenReady(tester, find.byKey(const Key('wifi-setup-next')));
        await pumpUntilFound(
          tester,
          find.byKey(const Key('wifi-setup-credentials')),
        );

        await tester.enterText(
          find.byKey(const Key('wifi-setup-ssid')),
          'RICOH_005301',
        );
        await tester.enterText(
          find.byKey(const Key('wifi-setup-password')),
          '5E005301',
        );
        await tester.pump();

        // Wrong model.
        h.server.model = 'RICOH GR IV';
        await tapWhenReady(tester, find.byKey(const Key('wifi-setup-connect')));
        await pumpUntilFound(
          tester,
          find.byKey(const Key('wifi-setup-error-notGr2')),
        );

        // Firmware older than 1.10.
        h.server.model = 'GR II';
        h.server.firmwareVersion = '01.00';
        await tapWhenReady(tester, find.byKey(const Key('wifi-setup-connect')));
        await pumpUntilFound(
          tester,
          find.byKey(const Key('wifi-setup-error-unsupportedFirmware')),
        );

        // A camera that answers but cannot be saved: a folder takes the place
        // of cameras.json.
        h.server.firmwareVersion = '03.00';
        Directory('${h.models.services.dataDir.path}/cameras.json')
            .createSync();
        await tapWhenReady(tester, find.byKey(const Key('wifi-setup-connect')));
        await pumpUntilFound(
          tester,
          find.byKey(const Key('wifi-setup-error-saveFailed')),
        );
        expect(find.byKey(const Key('wifi-setup-progress')), findsNothing);
      } finally {
        await h.dispose(tester);
      }
    },
  );

  testWidgets('GR II card, sheet power-off, failure view, details Edit Wi-Fi, '
      'Library and Live view', (tester) async {
    final h = await _Gr2TestHarness.create(tester, saveGr2: true);
    try {
      await h.pumpApp(tester);
      await pumpUntilFound(tester, find.byKey(const Key('camera-card')));

      // Card omits BLE power button and Looks; shows Experimental badge,
      // Wi-Fi off chip, Library and Shoot.
      expect(find.byKey(const Key('camera-card-power')), findsNothing);
      expect(find.byKey(const Key('camera-card-looks')), findsNothing);
      expect(find.byKey(const Key('camera-card-library')), findsOneWidget);
      expect(find.byKey(const Key('camera-card-shoot')), findsOneWidget);
      expect(find.byKey(const Key('experimental-badge')), findsOneWidget);
      expect(find.text('Wi-Fi off'), findsOneWidget);

      // Camera details has Camera Wi-Fi row and updates saved credentials.
      await tapWhenReady(tester, find.byKey(const Key('camera-card-more')));
      await pumpUntilFound(tester, find.byKey(const Key('camera-details')));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const Key('camera-details-wifi')), findsOneWidget);
      expect(find.text('Added'), findsOneWidget);

      await tapWhenReady(tester, find.byKey(const Key('camera-details-wifi')));
      await pumpUntilFound(
        tester,
        find.byKey(const Key('camera-wifi-ssid-field')),
      );
      await tester.enterText(
        find.byKey(const Key('camera-wifi-ssid-field')),
        'RICOH_005399',
      );
      await tester.pump();
      await tapWhenReady(tester, find.byKey(const Key('camera-wifi-save')));
      await pumpUntil(
        tester,
        () => h.models.cameras.current?.wifiSsid == 'RICOH_005399',
        reason: 'saved updated SSID',
      );
      h.server.ssid = 'RICOH_005399';
      await tester.pump(const Duration(milliseconds: 300));
      await tapWhenReady(
        tester,
        find.byKey(const Key('camera-details-back'), skipOffstage: false),
      );
      await pumpUntilFound(tester, find.byKey(const Key('camera-card')));
      await tester.pump(const Duration(milliseconds: 400));

      // Open Library: connects over Wi-Fi, syncs clock, lists photo once.
      await tapWhenReady(tester, find.byKey(const Key('camera-card-library')));
      await pumpUntil(
        tester,
        () => h.models.connection.status == ConnectionStatus.connected,
        reason: 'connected to mock GR II',
      );
      await pumpUntil(
        tester,
        () => h.server.datetimeUpdates.isNotEmpty,
        reason: 'HTTP clock sync sent',
      );

      // Camera sheet omits Bluetooth row and offers HTTP Turn camera off.
      await tapWhenReady(tester, find.byKey(const Key('camera-pill')));
      await pumpUntilFound(tester, find.byKey(const Key('camera-sheet')));
      expect(find.byKey(const Key('camera-sheet-bluetooth')), findsNothing);
      expect(find.byKey(const Key('camera-sheet-wifi')), findsOneWidget);
      expect(find.byKey(const Key('camera-sheet-power-off')), findsOneWidget);
      await tester.tapAt(const Offset(10, 10));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      // Open Shoot: goes straight to Live view without Remote switch, shows
      // Av from /v1/props, hides BLE drive/timer, shows WBMode chip, and
      // tap-to-focus locks AF with AF LOCKED unlock badge.
      await tapWhenReady(tester, find.byKey(const Key('camera-tab-shoot')));
      await pumpUntilFound(tester, find.byKey(const Key('shoot-live')));
      expect(find.byKey(const Key('shoot-remote')), findsNothing);
      expect(find.byKey(const Key('live-chip-drive')), findsNothing);
      expect(find.byKey(const Key('live-chip-timer')), findsNothing);
      await pumpUntilFound(tester, find.byKey(const Key('live-chip-WBMode')));
      expect(find.text('Av'), findsOneWidget);

      await pumpUntilFound(tester, find.byKey(const Key('live-picture')));
      await tapWhenReady(tester, find.byKey(const Key('live-picture')));
      await pumpUntilFound(tester, find.byKey(const Key('live-af-locked')));
      expect(h.server.focusLockCalls, greaterThanOrEqualTo(1));
      await tapWhenReady(tester, find.byKey(const Key('live-af-locked')));
      await pumpUntil(
        tester,
        () => h.server.focusUnlockCalls >= 1,
        reason: 'unlock focus call sent',
      );

      // HTTP power-off in camera sheet sends POST /v1/device/finish.
      await tapWhenReady(tester, find.byKey(const Key('camera-pill')));
      await pumpUntilFound(
        tester,
        find.byKey(const Key('camera-sheet-power-off-button')),
      );
      await tapWhenReady(
        tester,
        find.byKey(const Key('camera-sheet-power-off-button')),
      );
      await pumpUntil(
        tester,
        () => h.server.finishCalls == 1,
        reason: 'POST /v1/device/finish called',
      );
      expect(h.server.imgCtrlCalls, 0);
    } finally {
      await h.dispose(tester);
    }
  });

  test('GR II settingLabel formats empty av/tv, auto_hi, 10.D and effects', () {
    final l10n = lookupAppLocalizations(const Locale('en'));
    expect(settingLabel(l10n, 'av', ''), '---');
    expect(settingLabel(l10n, 'tv', ''), '---');
    expect(settingLabel(l10n, 'tv', '10.13'), '1/1.3');
    expect(settingLabel(l10n, 'tv', '10.25'), '1/2.5');
    expect(settingLabel(l10n, 'tv', '13.10'), '1.3"');
    expect(settingLabel(l10n, 'sv', 'auto_hi'), 'AUTO-HI');
    expect(settingLabel(l10n, 'effect', 'efc_miniature'), 'Miniaturize');
    expect(settingLabel(l10n, 'effect', 'efc_shiny'), 'Brilliance');
  });

  testWidgets('GR II connection failure shows tailored checks and Edit Wi-Fi', (
    tester,
  ) async {
    final h = await _Gr2TestHarness.create(tester, saveGr2: true);
    try {
      h.server.rejectRequests = true;
      await h.pumpApp(tester);
      await pumpUntilFound(tester, find.byKey(const Key('camera-card')));

      // Open Library when camera HTTP is unreachable -> failure view appears.
      await tapWhenReady(tester, find.byKey(const Key('camera-card-library')));
      await pumpUntilFound(tester, find.byKey(const Key('connect-edit-wifi')));
      expect(find.textContaining('Effect'), findsOneWidget);
      expect(find.byKey(const Key('connect-pair-again')), findsNothing);
    } finally {
      await h.dispose(tester);
    }
  });
}
