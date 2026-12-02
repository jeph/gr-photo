import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:gr_protocol/gr_protocol.dart';
import 'package:test/test.dart';

void main() {
  group('GrModel GR II', () {
    test('identifies GR II by model string with or without RICOH prefix', () {
      expect(GrModel.fromModelString('GR II'), GrModel.gr2);
      expect(GrModel.fromModelString('RICOH GR II'), GrModel.gr2);
      expect(GrModel.fromModelString('  GR II\u0000 '), GrModel.gr2);
      expect(GrModel.gr2.family, GrModelFamily.gr2);
      expect(GrModel.gr2.code, isNull);
      expect(GrModel.gr2.shortName, 'GR II');
      expect(GrModel.gr2.acceptedByGrWorld, isFalse);
    });

    test('fromCode never returns GR II', () {
      for (var i = 0; i < 20; i++) {
        expect(GrModel.fromCode(i), isNot(GrModel.gr2));
      }
    });
  });

  group('GrPairedCamera Wi-Fi-only persistence', () {
    test('round-trips Wi-Fi credentials through JSON', () {
      const camera = GrPairedCamera(
        deviceId: '',
        serialNumber: '1234567',
        modelName: 'GR II',
        firmwareRevision: '03.00',
        wifiSsid: 'RICOH_005301',
        wifiPassphrase: 'test-passphrase',
      );
      final restored = GrPairedCamera.fromJson(camera.toJson());
      expect(restored.deviceId, isEmpty);
      expect(restored.serialNumber, '1234567');
      expect(restored.model, GrModel.gr2);
      expect(restored.wifiSsid, 'RICOH_005301');
      expect(restored.wifiPassphrase, 'test-passphrase');
      expect(restored.wifiCredentials?.ssid, 'RICOH_005301');
      expect(restored.wifiCredentials?.passphrase, 'test-passphrase');
      expect(restored.wifiCredentials?.wifiSecurity, WifiSecurity.wpa2);

      final updated = restored.withWifiCredentials(
        ssid: 'RICOH_005302',
        passphrase: 'updated-pass',
      );
      expect(updated.wifiSsid, 'RICOH_005302');
      expect(updated.wifiPassphrase, 'updated-pass');
    });
  });

  group('GR II JSON and model quirks', () {
    test('repairs GR II unclosed 63-character key field in /v1/props', () {
      final key63 = 'a' * 63;
      final malformed =
          '{\n'
          '"errCode" : 200,\n'
          '"errMsg" : "OK",\n'
          '"model" : "GR II",\n'
          '"ssid" : "RICOH_005301",\n'
          '"key" : "$key63,\n'
          '"channel" : 1\n'
          '}';
      final decoded = decodeCameraJson(malformed);
      expect(decoded.issue, isNull);
      final props = GrProps(decoded.object!);
      expect(props.model, 'GR II');
      expect(props.wifiKey, key63);
      expect(props.raw['channel'], 1);
    });

    test('parses GR II lowercase latlng in GrPhotoInfo.location', () {
      final info = GrPhotoInfo({
        'errCode': 200,
        'errMsg': 'OK',
        'dir': '100RICOH',
        'file': 'R0000001.JPG',
        'latlng': '35.681236,139.767125',
      });
      expect(info.latLng, '35.681236,139.767125');
      expect(info.location, const GrPhotoLocation(35.681236, 139.767125));
    });

    test('parses GR II orientation and camera focus change events', () {
      final ori = GrChangeEvent.parse(
        '{"errCode": 200,"errMsg": "OK","changed": "orientation","ori": 6}\n',
      );
      expect(ori, isA<GrOrientationChange>());
      final orientation = ori as GrOrientationChange;
      expect(orientation.ori, 6);
      expect(orientation.cameraOrientation, GrCameraOrientation.verticalRight);

      final cam = GrChangeEvent.parse(
        '{"errCode": 200,"errMsg": "OK","changed": "camera", '
        '"focused": true, "focusLocked": true}\n',
      );
      expect(cam, isA<GrCameraChange>());
      final camera = cam as GrCameraChange;
      expect(camera.focused, isTrue);
      expect(camera.focusLocked, isTrue);
    });
  });

  group('GrSession Wi-Fi-only (GR II)', () {
    late HttpServer server;
    var connectionHeaders = <String?>[];
    var finishCalls = 0;
    var focusLockBodies = <String>[];
    var focusUnlockCalls = 0;
    var failProps = false;

    setUp(() async {
      connectionHeaders = [];
      finishCalls = 0;
      focusLockBodies = [];
      focusUnlockCalls = 0;
      failProps = false;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0)
        ..listen((req) async {
          connectionHeaders.add(
            req.headers.value(HttpHeaders.connectionHeader),
          );
          final path = req.uri.path;
          if (path == '/v1/changes' &&
              WebSocketTransformer.isUpgradeRequest(req)) {
            final ws = await WebSocketTransformer.upgrade(req);
            ws.listen((_) {});
            return;
          }
          if (path == '/v1/props') {
            if (failProps) {
              req.response.statusCode = 503;
              await req.response.close();
              return;
            }
            req.response
              ..headers.contentType = ContentType.json
              ..write(
                jsonEncode({
                  'errCode': 200,
                  'errMsg': 'OK',
                  'model': 'GR II',
                  'serialNo': '1234567',
                  'firmwareVersion': '03.00',
                  'ssid': 'RICOH_005301',
                  'battery': 60,
                  'storages': [
                    {
                      'name': 'sd1',
                      'equipped': true,
                      'available': true,
                      'remain': 412,
                    },
                    {
                      'name': 'in',
                      'equipped': true,
                      'available': true,
                      'remain': 0,
                    },
                  ],
                }),
              );
            await req.response.close();
            return;
          }
          if (path == '/v1/ping') {
            req.response
              ..headers.contentType = ContentType.json
              ..write(
                jsonEncode({
                  'errCode': 200,
                  'errMsg': 'OK',
                  'datetime': '2026-12-02T10:00:00',
                }),
              );
            await req.response.close();
            return;
          }
          if (path == '/v1/lens/focus/lock') {
            focusLockBodies.add(await utf8.decodeStream(req));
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
            return;
          }
          if (path == '/v1/lens/focus/unlock') {
            focusUnlockCalls++;
            req.response
              ..headers.contentType = ContentType.json
              ..write('{"errCode":200,"errMsg":"OK"}');
            await req.response.close();
            return;
          }
          if (path == '/v1/device/finish') {
            finishCalls++;
            req.response
              ..headers.contentType = ContentType.json
              ..write('{"errCode":200,"errMsg":"OK"}');
            await req.response.close();
            return;
          }
          req.response.statusCode = 404;
          await req.response.close();
        });
    });

    tearDown(() => server.close(force: true));

    test(
      'connects, sets Connection: close, locks focus, and powers off',
      () async {
        final wifi = _FakeWifi();
        final session = GrSession(
          transport: _UnusedBle(),
          wifi: wifi,
          host: server.address.address,
          options: const GrSessionOptions(
            livenessInterval: Duration(seconds: 60),
          ),
          httpFactory: (host, trace) =>
              GrHttpClient(host, port: server.port, trace: trace),
        );
        addTearDown(session.close);

        await session.connectWifi(
          credentials: const GrWifiCredentials(
            ssid: 'RICOH_005301',
            passphrase: 'test-passphrase',
            security: null,
            wifiSecurity: WifiSecurity.wpa2,
            securityAssumed: true,
          ),
          serial: '1234567',
          expectedModel: 'GR II',
        );

        expect(session.wifiOnly, isTrue);
        expect(session.phase, GrSessionPhase.connected);
        expect(session.http!.closeConnections, isTrue);
        expect(wifi.joins, 1);
        expect(connectionHeaders.first?.toLowerCase(), 'close');

        final focus = await session.http!.focusLockGr2(GrFocusPoint(50, 50));
        expect(focus.focused, isTrue);
        expect(focus.focusLocked, isTrue);
        expect(focusLockBodies, ['pos=50,50']);

        await session.http!.focusUnlockGr2();
        expect(focusUnlockCalls, 1);

        expect(await session.powerOff(), isTrue);
        expect(finishCalls, 1);
        expect(wifi.leaves, greaterThanOrEqualTo(1));
        expect(session.phase, GrSessionPhase.idle);
      },
    );

    test('recovers Wi-Fi-only link by rejoining without BLE', () async {
      final wifi = _FakeWifi();
      final session = GrSession(
        transport: _UnusedBle(),
        wifi: wifi,
        host: server.address.address,
        options: const GrSessionOptions(
          livenessInterval: Duration(seconds: 60),
          wifiRecoveryDelays: [Duration(milliseconds: 10)],
          maxWifiRecoveryAttempts: 3,
          verifyProbeTimeout: Duration(milliseconds: 200),
          verifyTimeout: Duration(seconds: 2),
        ),
        httpFactory: (host, trace) =>
            GrHttpClient(host, port: server.port, trace: trace),
      );
      addTearDown(session.close);

      await session.connectWifi(
        credentials: const GrWifiCredentials(
          ssid: 'RICOH_005301',
          passphrase: 'test-passphrase',
          security: null,
          wifiSecurity: WifiSecurity.wpa2,
          securityAssumed: true,
        ),
        serial: '1234567',
      );
      expect(wifi.joins, 1);

      final recovered = session.events.firstWhere(
        (e) => e.kind == 'recovery.done',
      );
      failProps = true;
      wifi
        ..onNextJoin = () {
          failProps = false;
        }
        ..emitLost();
      await recovered.timeout(const Duration(seconds: 5));
      expect(session.phase, GrSessionPhase.connected);
      expect(wifi.joins, 2);
    });
  });
}

final class _FakeWifi implements WifiNetworkControl {
  int joins = 0;
  int leaves = 0;
  bool _joined = false;
  void Function()? onNextJoin;
  final _lost = StreamController<void>.broadcast();

  void emitLost() => _lost.add(null);

  @override
  Future<void> join({
    required String ssid,
    required String passphrase,
    required WifiSecurity security,
    required Duration timeout,
    bool approved = false,
  }) async {
    joins++;
    _joined = true;
    onNextJoin?.call();
    onNextJoin = null;
  }

  @override
  Future<String?> currentSsid() async => _joined ? 'RICOH_005301' : null;

  @override
  Future<void> leave() async {
    leaves++;
    _joined = false;
  }

  @override
  Stream<void> get lost => _lost.stream;
}

final class _UnusedBle implements BleTransport {
  @override
  Future<BleAdapterState> adapterState() async => BleAdapterState.poweredOff;

  @override
  Stream<BleAdvertisement> scan({
    List<String> serviceUuids = const [],
    BleScanRate? rate,
  }) => throw StateError('Wi-Fi-only session must not scan BLE');

  @override
  Future<BleConnection> connect(
    String deviceId, {
    Duration timeout = const Duration(seconds: 35),
  }) => throw StateError('Wi-Fi-only session must not connect BLE');

  @override
  Future<void> close() async {}
}
