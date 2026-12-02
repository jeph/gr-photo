import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:gr_camera/src/library/camera_library.dart';
import 'package:gr_camera/src/platform/inert.dart';
import 'package:gr_protocol/gr_protocol.dart';

void main() {
  group('CameraBody & CameraFeature for GR II', () {
    test('reports GR II features accurately', () {
      const gr2 = CameraBody(model: GrModel.gr2, firmware: '03.00');
      expect(gr2.supports(CameraFeature.experimental), isTrue);
      expect(gr2.supports(CameraFeature.builtInFlash), isTrue);
      expect(gr2.supports(CameraFeature.singleActiveStorageListing), isTrue);
      expect(gr2.supports(CameraFeature.httpFocusLock), isTrue);
      expect(gr2.supports(CameraFeature.httpShutter), isTrue);
      expect(gr2.supports(CameraFeature.httpPowerOff), isTrue);
      expect(gr2.supports(CameraFeature.httpClockSync), isTrue);
      expect(gr2.supports(CameraFeature.whiteBalanceParam), isTrue);

      expect(gr2.supports(CameraFeature.bluetooth), isFalse);
      expect(gr2.supports(CameraFeature.geotagging), isFalse);
      expect(gr2.supports(CameraFeature.lookSlots), isFalse);
      expect(gr2.supports(CameraFeature.imageControlRead), isFalse);
      expect(gr2.supports(CameraFeature.nonJpegThumb), isFalse);
      expect(gr2.supports(CameraFeature.modeFilteredExposureLists), isFalse);

      const gr4 = CameraBody(model: GrModel.gr4, firmware: '1.20');
      expect(gr4.supports(CameraFeature.bluetooth), isTrue);
      expect(gr4.supports(CameraFeature.imageControlRead), isTrue);
      expect(gr4.supports(CameraFeature.nonJpegThumb), isTrue);
      expect(gr4.supports(CameraFeature.modeFilteredExposureLists), isTrue);
      expect(gr4.supports(CameraFeature.experimental), isFalse);
      expect(gr4.supports(CameraFeature.builtInFlash), isFalse);
      expect(gr4.supports(CameraFeature.httpShutter), isFalse);
    });

    test('CameraBody.fromProps parses GR II model and firmware', () {
      final props = GrProps({
        'errCode': 200,
        'errMsg': 'OK',
        'model': 'GR II',
        'firmwareVersion': '03.00',
      });
      final body = CameraBody.fromProps(props);
      expect(body.model, GrModel.gr2);
      expect(body.firmware, '03.00');
    });

    test('listedStorages returns [null] when singleStorage is true', () {
      final props = GrProps({
        'errCode': 200,
        'errMsg': 'OK',
        'storages': [
          {'name': 'sd1', 'equipped': true, 'available': true, 'remain': 100},
          {'name': 'in', 'equipped': true, 'available': true, 'remain': 4},
        ],
      });
      expect(listedStorages(props), ['sd1', 'in']);
      expect(listedStorages(props, singleStorage: true), [null]);
    });
  });

  group('WifiCameraSetup', () {
    late HttpServer server;
    var responseModel = 'GR II';
    var responseFirmware = '03.00';

    setUp(() async {
      responseModel = 'GR II';
      responseFirmware = '03.00';
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0)
        ..listen((req) async {
          if (req.uri.path == '/v1/props') {
            req.response
              ..headers.contentType = ContentType.json
              ..write(
                jsonEncode({
                  'errCode': 200,
                  'errMsg': 'OK',
                  'model': responseModel,
                  'serialNo': '1234567',
                  'firmwareVersion': responseFirmware,
                  'ssid': 'RICOH_005301',
                }),
              );
            await req.response.close();
            return;
          }
          req.response.statusCode = 404;
          await req.response.close();
        });
    });

    tearDown(() => server.close(force: true));

    GrCameraEnvironment makeEnv(_FakeWifi wifi) => GrCameraEnvironment(
      ble: _UnusedBle(),
      wifi: wifi,
      trace: (_) {},
      cameraHost: server.address.address,
      httpFactory: (host, trace) =>
          GrHttpClient(host, port: server.port, trace: trace),
    );

    test('joins and verifies GR II, keeping Wi-Fi active on success', () async {
      final wifi = _FakeWifi();
      final stages = <WifiSetupStage>[];
      final setup = WifiCameraSetup(
        makeEnv(wifi),
        ssid: ' RICOH_005301 ',
        passphrase: 'test-passphrase',
      );

      final camera = await setup.start(onStage: stages.add);
      expect(stages, [WifiSetupStage.joining, WifiSetupStage.verifying]);
      expect(camera.deviceId, '');
      expect(camera.serialNumber, '1234567');
      expect(camera.model, GrModel.gr2);
      expect(camera.firmwareRevision, '03.00');
      expect(camera.wifiSsid, 'RICOH_005301');
      expect(camera.wifiPassphrase, 'test-passphrase');
      expect(wifi.leaves, 0);
    });

    test('rejects non-GR II camera and leaves Wi-Fi', () async {
      responseModel = 'RICOH GR IV';
      final wifi = _FakeWifi();
      final setup = WifiCameraSetup(
        makeEnv(wifi),
        ssid: 'RICOH_005301',
        passphrase: 'test-passphrase',
      );

      await expectLater(
        setup.start(),
        throwsA(
          isA<WifiSetupException>().having(
            (e) => e.reason,
            'reason',
            WifiSetupFailure.notGr2,
          ),
        ),
      );
      expect(wifi.leaves, 1);
    });

    test('rejects GR II firmware older than 1.10', () async {
      responseFirmware = '01.00';
      final wifi = _FakeWifi();
      final setup = WifiCameraSetup(
        makeEnv(wifi),
        ssid: 'RICOH_005301',
        passphrase: 'test-passphrase',
      );

      await expectLater(
        setup.start(),
        throwsA(
          isA<WifiSetupException>().having(
            (e) => e.reason,
            'reason',
            WifiSetupFailure.unsupportedFirmware,
          ),
        ),
      );
      expect(wifi.leaves, 1);
    });

    test('maps declined and VPN join errors', () async {
      final declinedWifi = _FakeWifi()..joinError = const WifiJoinDeclined('');
      await expectLater(
        WifiCameraSetup(
          makeEnv(declinedWifi),
          ssid: 'RICOH_005301',
          passphrase: 'test-passphrase',
        ).start(),
        throwsA(
          isA<WifiSetupException>().having(
            (e) => e.reason,
            'reason',
            WifiSetupFailure.declined,
          ),
        ),
      );

      final vpnWifi = _FakeWifi()..joinError = const WifiJoinVpnSuspected('');
      await expectLater(
        WifiCameraSetup(
          makeEnv(vpnWifi),
          ssid: 'RICOH_005301',
          passphrase: 'test-passphrase',
        ).start(),
        throwsA(
          isA<WifiSetupException>().having(
            (e) => e.reason,
            'reason',
            WifiSetupFailure.vpnSuspected,
          ),
        ),
      );
    });
  });

  group('CameraSession GR II end-to-end (directHttp)', () {
    late HttpServer server;
    WebSocket? ws;
    var exposureMode = 'AV';
    var state = 'idle';
    var focusMode = 'AF';
    var afMode = 'spot';
    var focused = false;
    var focusLocked = false;
    var emitWsOnFocus = true;
    var focusDelay = const Duration(milliseconds: 20);
    var delayLockHttpReply = Duration.zero;
    var dropLockOnShoot = false;
    var propsCalls = 0;
    var focusUnlockCalls = 0;
    final shootBodies = <String>[];
    final deviceParams = <String>[];
    var shootStarts = 0;
    var shootFinishes = 0;
    var powerOffs = 0;

    setUp(() async {
      ws = null;
      exposureMode = 'AV';
      state = 'idle';
      focusMode = 'AF';
      afMode = 'spot';
      focused = false;
      focusLocked = false;
      emitWsOnFocus = true;
      focusDelay = const Duration(milliseconds: 20);
      delayLockHttpReply = Duration.zero;
      dropLockOnShoot = false;
      propsCalls = 0;
      focusUnlockCalls = 0;
      shootBodies.clear();
      deviceParams.clear();
      shootStarts = 0;
      shootFinishes = 0;
      powerOffs = 0;

      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0)
        ..listen((req) async {
          final path = req.uri.path;
          if (path == '/v1/changes' &&
              WebSocketTransformer.isUpgradeRequest(req)) {
            ws = await WebSocketTransformer.upgrade(req);
            ws!.listen((_) {});
            return;
          }
          if (path == '/v1/props') {
            propsCalls++;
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
                  'exposureMode': exposureMode,
                  'state': state,
                  'focused': focused,
                  'focusLocked': focusLocked,
                  'focusMode': focusMode,
                  'AFMode': afMode,
                  'av': '2.8',
                  'avList': ['2.8', '4.0', '5.6'],
                  'tv': '',
                  'tvList': ['1.250', '1.500'],
                  'sv': 'auto',
                  'svList': ['auto', 'auto_hi', '200'],
                  'xv': '0.0',
                  'xvList': ['-0.3', '0.0', '+0.3'],
                  'WBMode': 'auto',
                  'WBModeList': ['auto', 'daylight'],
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
                      'remain': 4,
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
                '{"errCode":200,"errMsg":"OK",'
                '"datetime":"2020-01-01T00:00:00"}',
              );
            await req.response.close();
            return;
          }
          if (path == '/v1/params/device') {
            deviceParams.add(await utf8.decodeStream(req));
            req.response
              ..headers.contentType = ContentType.json
              ..write('{"errCode":200,"errMsg":"OK"}');
            await req.response.close();
            return;
          }
          if (path == '/v1/liveview') {
            req.response
              ..statusCode = 200
              ..headers.set(
                'content-type',
                'multipart/x-mixed-replace; boundary=frame',
              );
            // Minimal valid JPEG SOI/EOI frame.
            const jpeg = [0xFF, 0xD8, 0xFF, 0xD9];
            req.response
              ..add(
                utf8.encode(
                  '--frame\r\nContent-Type: image/jpeg\r\n'
                  'Content-Length: ${jpeg.length}\r\n\r\n',
                ),
              )
              ..add(jpeg)
              ..add(utf8.encode('\r\n'));
            await req.response.flush();
            return;
          }
          if (path == '/v1/lens/focus/lock') {
            await utf8.decodeStream(req);
            final preFocused = focused;
            final preLocked = focusLocked;
            unawaited(
              Future<void>.delayed(focusDelay).then((_) async {
                if (preLocked) {
                  focused = false;
                  focusLocked = false;
                  if (emitWsOnFocus) {
                    ws?.add(
                      '{"errCode":200,"errMsg":"OK","changed":"camera",'
                      '"focused":false,"focusLocked":false}\n',
                    );
                  }
                  await Future<void>.delayed(const Duration(milliseconds: 20));
                }
                focused = true;
                focusLocked = true;
                if (emitWsOnFocus) {
                  ws?.add(
                    '{"errCode":200,"errMsg":"OK","changed":"camera",'
                    '"focused":true,"focusLocked":true}\n',
                  );
                }
              }),
            );
            if (delayLockHttpReply > Duration.zero) {
              await Future<void>.delayed(delayLockHttpReply);
            }
            // Real GR II firmware returns pre-lock state immediately before AF
            // finishes, then pushes focused/focusLocked over WebSocket.
            req.response
              ..headers.contentType = ContentType.json
              ..write(
                jsonEncode({
                  'errCode': 200,
                  'errMsg': 'OK',
                  'focused': preFocused,
                  'focusLocked': preLocked,
                }),
              );
            await req.response.close();
            return;
          }
          if (path == '/v1/lens/focus/unlock') {
            focusUnlockCalls++;
            focused = false;
            focusLocked = false;
            req.response
              ..headers.contentType = ContentType.json
              ..write('{"errCode":200,"errMsg":"OK"}');
            await req.response.close();
            return;
          }
          if (path == '/v1/camera/shoot') {
            shootBodies.add(await utf8.decodeStream(req));
            req.response
              ..headers.contentType = ContentType.json
              ..write(
                jsonEncode({
                  'errCode': 200,
                  'errMsg': 'OK',
                  'focused': focused,
                  'focusLocked': focusLocked,
                  'captured': true,
                }),
              );
            await req.response.close();
            if (dropLockOnShoot && focusLocked) {
              focused = false;
              focusLocked = false;
              ws?.add(
                '{"errCode":200,"errMsg":"OK","changed":"camera",'
                '"focused":false,"focusLocked":false}\n',
              );
            }
            ws?.add('{"errCode":200,"errMsg":"OK","changed":"storage"}\n');
            return;
          }
          if (path == '/v1/camera/shoot/start') {
            shootStarts++;
            state = 'busy';
            req.response
              ..headers.contentType = ContentType.json
              ..write('{"errCode":200,"errMsg":"OK"}');
            await req.response.close();
            return;
          }
          if (path == '/v1/camera/shoot/finish') {
            shootFinishes++;
            state = 'idle';
            req.response
              ..headers.contentType = ContentType.json
              ..write('{"errCode":200,"errMsg":"OK"}');
            await req.response.close();
            return;
          }
          if (path == '/v1/photos/latest/info') {
            req.response
              ..headers.contentType = ContentType.json
              ..write(
                '{"errCode":200,"errMsg":"OK","dir":"100RICOH",'
                '"file":"R0000042.JPG"}',
              );
            await req.response.close();
            return;
          }
          if (path == '/v1/device/finish') {
            powerOffs++;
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

    tearDown(() async {
      await ws?.close();
      await server.close(force: true);
    });

    test('connects, syncs clock, focuses, shoots, tracks orientation and '
        'powers off', () async {
      final env = GrCameraEnvironment.directHttp(
        uri: Uri.parse('http://127.0.0.1:${server.port}'),
        trace: (_) {},
        location: const InertPhoneLocation(),
      );
      final session = CameraSession(
        env,
        consent: WifiConsent(
          ask: (_) async => true,
          askAgain: (_) async => true,
          cameraApproved: () => true,
          joined: () async {},
        ),
      );
      addTearDown(session.close);

      session.geotagging.configure(
        const GeotagSettings(live: false, syncClock: true),
        notice: (_) => const LocationRunNotice(
          run: 'test',
          title: 't',
          text: 't',
          stopLabel: 's',
          channel: 'c',
        ),
        onStopped: () async {},
      );

      await session.connectWifi(
        ssid: 'RICOH_005301',
        passphrase: 'test-passphrase',
        serial: '1234567',
        saved: const CameraBody(model: GrModel.gr2, firmware: '03.00'),
      );

      expect(session.wifiOnly, isTrue);
      expect(session.body.model, GrModel.gr2);
      expect(session.firmwareRevision, '03.00');

      // HTTP clock sync runs automatically on connect when syncClock is on.
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(deviceParams.any((b) => b.startsWith('datetime=')), isTrue);

      final live = session.liveView..start();
      await Future<void>.delayed(const Duration(milliseconds: 100));

      // Focus lock via POST /v1/lens/focus/lock + WS camera change.
      expect(live.canFocus, isTrue);
      await live.focusAt(const Offset(0.5, 0.5));
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(live.focusLocked, isTrue);
      expect(live.focus?.state, FocusState.focused);

      // Still shutter uses af=camera while focus is locked and keeps the lock
      // while the camera still holds it (without dropping it synchronously).
      await live.shoot();
      expect(live.focusLocked, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(shootBodies, ['af=camera']);
      expect(live.focusLocked, isTrue);
      expect(live.shots.map((s) => '${s.path}'), ['100RICOH/R0000042.JPG']);

      // Explicit unlock sends POST /v1/lens/focus/unlock and clears lock.
      await live.unlockFocus();
      expect(focusUnlockCalls, 1);
      expect(live.focusLocked, isFalse);

      // Next still shutter without lock uses af=on.
      await live.shoot();
      expect(shootBodies, ['af=camera', 'af=on']);

      // Orientation change via WS.
      ws!.add(
        '{"errCode":200,"errMsg":"OK","changed":"orientation","ori":6}\n',
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(live.orientation, GrCameraOrientation.verticalRight);

      // Library maps thumb -> view for DNG/MOV on GR II, keeping thumb for JPG.
      final lib = session.library!;
      expect(
        lib.wireImageSize(
          CameraFile(null, GrPhotoPath('100RICOH', 'R0000001.JPG')),
          GrImageSize.thumb,
        ),
        GrImageSize.thumb,
      );
      expect(
        lib.wireImageSize(
          CameraFile(null, GrPhotoPath('100RICOH', 'R0000001.DNG')),
          GrImageSize.thumb,
        ),
        GrImageSize.view,
      );
      expect(
        lib.wireImageSize(
          CameraFile(null, GrPhotoPath('101RICOH', 'R0000002.MOV')),
          GrImageSize.thumb,
        ),
        GrImageSize.view,
      );

      // GR II exposure editability follows exposureMode even when avList/tvList
      // are full: in AV, av/sv/xv are editable while tv is locked.
      expect(live.isSettingEditable('av'), isTrue);
      expect(live.isSettingEditable('tv'), isFalse);
      expect(live.isSettingEditable('sv'), isTrue);
      expect(live.isSettingEditable('xv'), isTrue);

      // In P mode, neither av nor tv is editable.
      exposureMode = 'P';
      ws!.add('{"errCode":200,"errMsg":"OK","changed":"camera"}\n');
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(live.isSettingEditable('av'), isFalse);
      expect(live.isSettingEditable('tv'), isFalse);
      expect(live.isSettingEditable('sv'), isTrue);
      expect(live.isSettingEditable('xv'), isTrue);

      // In M mode, av/tv/sv are editable while xv is locked.
      exposureMode = 'M';
      ws!.add('{"errCode":200,"errMsg":"OK","changed":"camera"}\n');
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(live.isSettingEditable('av'), isTrue);
      expect(live.isSettingEditable('tv'), isTrue);
      expect(live.isSettingEditable('sv'), isTrue);
      expect(live.isSettingEditable('xv'), isFalse);

      // Movie mode disables touch focus and toggles shootStart / shootFinish.
      exposureMode = 'movie';
      ws!.add('{"errCode":200,"errMsg":"OK","changed":"camera"}\n');
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(live.canFocus, isFalse);
      await live.shoot();
      expect(shootStarts, 1);
      await Future<void>.delayed(const Duration(milliseconds: 80));
      await live.shoot();
      expect(shootFinishes, 1);

      live.stop();
      expect(await session.powerOff(), isTrue);
      expect(powerOffs, 1);
    });

    Future<CameraSession> connectGr2() async {
      final env = GrCameraEnvironment.directHttp(
        uri: Uri.parse('http://127.0.0.1:${server.port}'),
        trace: (_) {},
        location: const InertPhoneLocation(),
      );
      final session = CameraSession(
        env,
        consent: WifiConsent(
          ask: (_) async => true,
          askAgain: (_) async => true,
          cameraApproved: () => true,
          joined: () async {},
        ),
      );
      addTearDown(session.close);
      await session.connectWifi(
        ssid: 'RICOH_005301',
        passphrase: 'test-passphrase',
        serial: '1234567',
        saved: const CameraBody(model: GrModel.gr2, firmware: '03.00'),
      );
      return session;
    }

    test('WebSocket orientation survives settings polls that omit '
        'cameraOrientation', () async {
      final session = await connectGr2();
      final live = session.liveView..start();
      await Future<void>.delayed(const Duration(milliseconds: 100));

      ws!.add(
        '{"errCode":200,"errMsg":"OK","changed":"orientation","ori":6}\n',
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(live.orientation, GrCameraOrientation.verticalRight);

      // Wait for at least one 1 s settings poll (GR II /v1/props omits
      // cameraOrientation) and confirm the portrait orientation is kept.
      final callsBefore = propsCalls;
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      expect(propsCalls, greaterThan(callsBefore));
      expect(live.orientation, GrCameraOrientation.verticalRight);

      // A later orientation event still updates it.
      ws!.add(
        '{"errCode":200,"errMsg":"OK","changed":"orientation","ori":8}\n',
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(live.orientation, GrCameraOrientation.verticalLeft);
      live.stop();
    });

    test('focus lock initializes from /v1/props and resolves from poll when '
        'WebSocket camera change is missed', () async {
      focused = true;
      focusLocked = true;
      final session = await connectGr2();
      final live = session.liveView..start();
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(live.focusLocked, isTrue);

      await live.unlockFocus();
      expect(live.focusLocked, isFalse);

      // Tap to focus with no WebSocket camera change: the next 1 s /v1/props
      // poll must reconcile focusLocked and resolve the focus mark.
      emitWsOnFocus = false;
      await live.focusAt(const Offset(0.4, 0.6));
      expect(live.focus?.state, FocusState.focusing);
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      expect(live.focusLocked, isTrue);
      expect(live.focus?.state, FocusState.focused);
      live.stop();
    });

    test('shutter waits for pending tap-to-focus and uses af=camera, then '
        'follows camera unlock', () async {
      focusDelay = const Duration(milliseconds: 120);
      final session = await connectGr2();
      final live = session.liveView..start();
      await Future<void>.delayed(const Duration(milliseconds: 100));

      // Tap focus and press shutter immediately while AF is still running.
      unawaited(live.focusAt(const Offset(0.5, 0.5)));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await live.shoot();

      expect(shootBodies, ['af=camera']);
      expect(live.focusLocked, isTrue);

      // Second shot while lock is still held also uses af=camera; when the
      // camera drops the lock at sequence end, the app updates and a third
      // shot uses af=on.
      dropLockOnShoot = true;
      await live.shoot();
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(shootBodies, ['af=camera', 'af=camera']);
      expect(live.focusLocked, isFalse);
      expect(live.focus, isNull);

      await live.shoot();
      expect(shootBodies, ['af=camera', 'af=camera', 'af=on']);
      live.stop();
    });

    test('re-tap while locked waits for unlock then relock, and early WS '
        'completion before HTTP reply stays resolved', () async {
      final session = await connectGr2();
      final live = session.liveView..start();
      await Future<void>.delayed(const Duration(milliseconds: 100));

      // First lock where WS camera change beats the delayed HTTP reply.
      focusDelay = const Duration(milliseconds: 10);
      delayLockHttpReply = const Duration(milliseconds: 80);
      await live.focusAt(const Offset(0.3, 0.3));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(live.focusLocked, isTrue);
      expect(live.focus?.state, FocusState.focused);

      // Re-tap while locked: pre-unlock WS event must be ignored until the
      // camera drops the old lock and establishes the new one.
      delayLockHttpReply = Duration.zero;
      focusDelay = const Duration(milliseconds: 40);
      unawaited(live.focusAt(const Offset(0.7, 0.7)));
      await Future<void>.delayed(const Duration(milliseconds: 10));
      ws!.add(
        '{"errCode":200,"errMsg":"OK","changed":"camera",'
        '"focused":true,"focusLocked":true}\n',
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(live.focus?.state, FocusState.focusing);

      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(live.focusLocked, isTrue);
      expect(live.focus?.state, FocusState.focused);
      expect(live.focus?.at, const Offset(0.7, 0.7));
      live.stop();
    });
  });
}

final class _FakeWifi implements WifiNetworkControl {
  int leaves = 0;
  Exception? joinError;

  @override
  Future<void> join({
    required String ssid,
    required String passphrase,
    required WifiSecurity security,
    required Duration timeout,
    bool approved = false,
  }) async {
    if (joinError != null) throw joinError!;
  }

  @override
  Future<String?> currentSsid() async => null;

  @override
  Future<void> leave() async {
    leaves++;
  }

  @override
  Stream<void> get lost => const Stream.empty();
}

final class _UnusedBle implements BleTransport {
  @override
  Future<BleAdapterState> adapterState() async => BleAdapterState.poweredOff;

  @override
  Stream<BleAdvertisement> scan({
    List<String> serviceUuids = const [],
    BleScanRate? rate,
  }) => const Stream.empty();

  @override
  Future<BleConnection> connect(
    String deviceId, {
    Duration timeout = const Duration(seconds: 35),
  }) => throw StateError('unused');

  @override
  Future<void> close() async {}
}
