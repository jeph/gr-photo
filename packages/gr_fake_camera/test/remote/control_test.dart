import 'dart:convert';
import 'dart:io';

import 'package:gr_fake_camera/gr_fake_camera.dart';
import 'package:gr_protocol/gr_protocol.dart';
import 'package:test/test.dart';

import '../support.dart';
import 'remote_support.dart';

void main() {
  late VirtualCamera program;
  late FakeGrCamera camera;
  late HttpClient http;
  late Uri base;

  Future<void> start([FakeCameraConfig? config]) async {
    program = await VirtualCamera.start(config ?? fastConfig(bonded: true));
    camera = program.camera;
    final control = VirtualCameraControl(program.link);
    base = Uri.parse('http://127.0.0.1:${await control.start()}');
    http = HttpClient();
    addTearDown(() async {
      http.close(force: true);
      await control.close();
      await program.close();
    });
  }

  Future<(int, Map<String, Object?>)> send(
    String method,
    String path, {
    String? body,
    Map<String, String> headers = const {},
  }) async {
    final request = await http.openUrl(method, base.resolve(path));
    headers.forEach(request.headers.set);
    if (body != null) request.write(body);
    final response = await request.close();
    final text = await utf8.decodeStream(response);
    return (response.statusCode, jsonDecode(text) as Map<String, Object?>);
  }

  /// Whether the camera accepted the action, and the state after it.
  Future<(bool, Map<String, Object?>)> act(
    String name, [
    Map<String, Object?> body = const {},
  ]) async {
    final (status, answer) = await send(
      'POST',
      '/actions/$name',
      body: jsonEncode(body),
    );
    expect(status, 200, reason: '$answer');
    return (
      answer['accepted']! as bool,
      answer['state']! as Map<String, Object?>,
    );
  }

  Future<void> expectAction(
    String name,
    Map<String, Object?> body, {
    required bool accepted,
    Map<String, Object?> state = const {},
  }) async {
    final (done, after) = await act(name, body);
    expect(done, accepted, reason: '$name $body');
    expect(
      after,
      allOf([for (final e in state.entries) containsPair(e.key, e.value)]),
    );
  }

  test('state describes the camera and its phone', () async {
    await start();
    final (status, idle) = await send('GET', '/state');
    expect(status, 200);
    expect(idle, {
      'powered': true,
      'inRange': true,
      'bonded': true,
      'pairing': 'closed',
      'pairingSetting': 'off',
      'bluetoothLinks': 0,
      'wifiOn': false,
      'wifiJoined': false,
      'battery': 82,
      'mode': 'AV',
      'pictures': camera.photos.length,
      'newestPicture': '${camera.photos.last.path}',
      'liveViewStreams': 0,
      'clientConnected': false,
      'computerNetwork': null,
    });
    final phone = await RemoteFakeCamera.connect(program.address);
    addTearDown(phone.close);
    await phone.transport.connect(camera.config.deviceId, timeout: ms(500));
    final (_, state) = await send('GET', '/state');
    expect((state['clientConnected'], state['bluetoothLinks']), (true, 1));
  });

  test('power-off and power-on press the power button', () async {
    await start();
    await expectAction('power-on', {}, accepted: false);
    await expectAction(
      'power-off',
      {},
      accepted: true,
      state: {'powered': false},
    );
    await expectAction('power-off', {}, accepted: false);
    expect((await camera.transport.scan().first).deviceId, isNotEmpty);

    await expectAction('power-off', {'bluetooth': false}, accepted: true);
    await expectAction('power-off', {'bluetooth': false}, accepted: false);
    await expectLater(
      camera.transport.connect(camera.config.deviceId, timeout: ms(5)),
      throwsA(isA<BleException>()),
    );
    await expectAction(
      'power-on',
      {},
      accepted: true,
      state: {'powered': true},
    );
    await camera.transport.connect(camera.config.deviceId, timeout: ms(500));
  });

  test('wifi takes the access point up and down', () async {
    await start();
    await expectAction('wifi', {'on': false}, accepted: false);
    await expectAction(
      'wifi',
      {'on': true},
      accepted: true,
      state: {'wifiOn': true},
    );
    await expectAction('wifi', {'on': true}, accepted: false);
    await camera.wifi.join(
      ssid: camera.config.ssid,
      passphrase: camera.config.passphrase,
      security: WifiSecurity.wpa2,
      timeout: const Duration(seconds: 5),
    );
    await expectAction(
      'wifi',
      {'on': false},
      accepted: true,
      state: {'wifiOn': false, 'wifiJoined': false},
    );
    await act('power-off');
    await expectAction('wifi', {'on': true}, accepted: false);
  });

  test('range takes the camera away and brings it back', () async {
    await start();
    await camera.transport.connect(camera.config.deviceId, timeout: ms(500));
    await expectAction('range', {'on': true}, accepted: false);
    await expectAction(
      'range',
      {'on': false},
      accepted: true,
      state: {'inRange': false, 'bluetoothLinks': 0, 'powered': true},
    );
    expect(await httpAnswers(camera.httpPort!), isFalse);
    await expectAction(
      'range',
      {'on': true},
      accepted: true,
      state: {'inRange': true},
    );
    expect(await httpAnswers(camera.httpPort!), isTrue);
  });

  test('drop-bluetooth drops the links there are', () async {
    await start();
    await expectAction('drop-bluetooth', {}, accepted: false);
    final link = await camera.transport.connect(
      camera.config.deviceId,
      timeout: ms(500),
    );
    await expectAction(
      'drop-bluetooth',
      {},
      accepted: true,
      state: {'bluetoothLinks': 0},
    );
    expect((await link.disconnected).requested, isFalse);
  });

  group('pairing', () {
    /// Asks to pair and waits until the camera shows its code.
    Future<({Future<Object?> answer})> ask() async {
      final link = await camera.transport.connect(
        camera.config.deviceId,
        timeout: ms(500),
      );
      const probe = GrBleCatalog.batteryLevel;
      final asked = link
          .pair(
            probeServiceUuid: probe.service.uuid,
            probeCharacteristicUuid: probe.uuid,
            timeout: const Duration(seconds: 5),
          )
          .then<Object?>((_) => null, onError: (Object error) => error);
      await until(() => camera.pairingPending);
      return (answer: asked);
    }

    test('a GR IV pairs with OK on the camera', () async {
      await start(fastConfig());
      await expectAction('pairing', {'do': 'confirm'}, accepted: false);
      await expectAction('pairing', {'do': 'reject'}, accepted: false);
      await expectAction('pairing', {'do': 'forget'}, accepted: false);
      await expectAction(
        'pairing',
        {'do': 'open'},
        accepted: true,
        state: {'pairing': 'open'},
      );
      await expectAction('pairing', {'do': 'open'}, accepted: false);

      final (:answer) = await ask();
      await expectAction(
        'pairing',
        {'do': 'enter-code'},
        accepted: false,
        state: {'pairing': 'pending'},
      );
      await expectAction(
        'pairing',
        {'do': 'confirm'},
        accepted: true,
        state: {'pairing': 'closed', 'bonded': true},
      );
      expect(await answer, isNull);
      await expectAction(
        'pairing',
        {'do': 'forget'},
        accepted: true,
        state: {'bonded': false},
      );
    });

    test('a GR III pairs with its code typed on the phone', () async {
      await start(
        FakeCameraConfig(
          model: 'RICOH GR III',
          executePairingOpen: true,
          connectDelay: ms(1),
        ),
      );
      final (:answer) = await ask();
      await expectAction('pairing', {'do': 'confirm'}, accepted: false);
      await expectAction(
        'pairing',
        {'do': 'enter-code'},
        accepted: true,
        state: {'bonded': true},
      );
      expect(await answer, isNull);
    });

    test('a rejected pairing fails on the phone', () async {
      await start(fastConfig(executePairingOpen: true));
      final (:answer) = await ask();
      await expectAction(
        'pairing',
        {'do': 'reject'},
        accepted: true,
        state: {'pairing': 'closed', 'bonded': false},
      );
      expect(
        await answer,
        isA<BleException>().having(
          (e) => e.code,
          'code',
          BleErrorCode.unauthorized,
        ),
      );
    });
  });

  test(
    'add-picture adds the newest shot, unless the camera is off or full',
    () async {
      await start(fastConfig(remainingPictures: 1));
      final before = camera.photos.length;
      await expectAction(
        'add-picture',
        {},
        accepted: true,
        state: {'pictures': before + 1},
      );
      final added = camera.photos.last;
      expect(added.extension, 'JPG');
      expect(
        (await send('GET', '/state')).$2,
        containsPair('newestPicture', '${added.path}'),
      );
      expect(
        camera.photos.where((p) => p.dateTime.isAfter(added.dateTime)),
        isEmpty,
      );
      await expectAction('add-picture', {}, accepted: false);

      await start();
      await act('power-off');
      await expectAction('add-picture', {}, accepted: false);
    },
  );

  test('delete-picture deletes a file that is there', () async {
    await start();
    final photo = camera.photos.first;
    final before = camera.photos.length;
    final left = camera.remainingPictures;
    await expectAction(
      'delete-picture',
      {'path': '${photo.path}'},
      accepted: true,
      state: {'pictures': before - 1},
    );
    expect(camera.photos, isNot(contains(photo)));
    expect(camera.remainingPictures, left + 1);
    await expectAction('delete-picture', {
      'path': '${photo.path}',
    }, accepted: false);
    await act('power-off');
    await expectAction('delete-picture', {
      'path': '${camera.photos.first.path}',
    }, accepted: false);
  });

  test('battery, orientation and mode set what the camera reports', () async {
    await start();
    await expectAction(
      'battery',
      {'level': 35},
      accepted: true,
      state: {'battery': 35},
    );
    for (final (exif, orientation) in [
      (6, GrCameraOrientation.verticalRight),
      (3, GrCameraOrientation.reverse),
      (8, GrCameraOrientation.verticalLeft),
      (1, GrCameraOrientation.positive),
    ]) {
      await expectAction('orientation', {'value': exif}, accepted: true);
      expect(camera.orientation, orientation);
    }
    await expectAction(
      'mode',
      {'value': 'tv'},
      accepted: true,
      state: {'mode': 'TV'},
    );
    expect(camera.exposureMode, BleExposureMode.tv);
    await expectAction(
      'mode',
      {'value': 'U2'},
      accepted: true,
      state: {'mode': 'U2'},
    );
  });

  test("phone-bluetooth turns the phone's own Bluetooth off and on", () async {
    await start();
    await camera.transport.connect(camera.config.deviceId, timeout: ms(500));
    await expectAction('phone-bluetooth', {'on': true}, accepted: false);
    await expectAction(
      'phone-bluetooth',
      {'on': false},
      accepted: true,
      state: {'bluetoothLinks': 0, 'powered': true},
    );
    expect(await camera.transport.adapterState(), BleAdapterState.poweredOff);
    await expectAction('phone-bluetooth', {'on': true}, accepted: true);
    expect(await camera.transport.adapterState(), BleAdapterState.poweredOn);
  });

  test("pairing-setting answers a Mac's prompts and ends what holds the "
      'setting on', () async {
    await start();
    final setting = camera.pairingSetting;
    await expectAction('pairing-setting', {'do': 'allow'}, accepted: false);
    await expectAction('pairing-setting', {'do': 'decline'}, accepted: true);
    await expectLater(
      setting.turnOn(),
      throwsA(isA<PairingSettingException>()),
    );
    await expectAction('pairing-setting', {'do': 'allow'}, accepted: true);
    await expectAction('pairing-setting', {'do': 'expire'}, accepted: false);
    for (final (step, after) in [('expire', 'off'), ('kill', 'left-on')]) {
      await setting.turnOn();
      expect((await send('GET', '/state')).$2['pairingSetting'], 'held');
      await expectAction(
        'pairing-setting',
        {'do': step},
        accepted: true,
        state: {'pairingSetting': after},
      );
    }
  });

  test("computer-network plays the computer's other connections, which the "
      'app hears of at once and when it connects', () async {
    await start();
    final before = await RemoteFakeCamera.connect(program.address);
    addTearDown(before.close);
    final heard = before.computerNetworkChanges.take(2).toList();
    await expectAction(
      'computer-network',
      {'staysOnline': true},
      accepted: true,
      state: {
        'computerNetwork': {
          'staysOnline': true,
          'addressConflict': false,
          'stillOnCamera': false,
        },
      },
    );
    await expectAction('computer-network', {
      'staysOnline': true,
    }, accepted: false);
    await expectAction('computer-network', {
      'staysOnline': true,
      'addressConflict': true,
      'stillOnCamera': true,
    }, accepted: true);
    const last = ComputerNetwork(
      staysOnline: true,
      addressConflict: true,
      stillOnCamera: true,
    );
    expect(await heard, [const ComputerNetwork(staysOnline: true), last]);

    final after = await RemoteFakeCamera.connect(program.address);
    addTearDown(after.close);
    expect(await after.computerNetworkChanges.first, last);
  });

  group('refuses', () {
    for (final (name, body) in [
      ('battery', '{"level":101}'),
      ('battery', '{"level":"35"}'),
      ('orientation', '{"value":2}'),
      ('mode', '{"value":"X"}'),
      ('wifi', '{}'),
      ('range', '{"on":1}'),
      ('pairing', '{"do":"ok"}'),
      ('pairing-setting', '{"do":"ok"}'),
      ('delete-picture', '{"path":"R0000231.JPG"}'),
      ('power-on', '{"on":true}'),
      ('power-off', '{"bluetooth":0}'),
      ('add-picture', '[]'),
      ('add-picture', '{'),
    ]) {
      test('$name $body with 400', () async {
        await start();
        final before = (await send('GET', '/state')).$2;
        final (status, answer) = await send(
          'POST',
          '/actions/$name',
          body: body,
        );
        expect(status, 400);
        expect(answer.keys, ['error']);
        expect((await send('GET', '/state')).$2, before);
      });
    }

    test('unknown routes, wrong methods and web pages', () async {
      await start();
      expect((await send('GET', '/nothing')).$1, 404);
      expect((await send('POST', '/actions/fly')).$1, 404);
      expect((await send('POST', '/state')).$1, 405);
      expect((await send('GET', '/actions/power-off')).$1, 405);
      final (status, _) = await send(
        'POST',
        '/actions/power-off',
        headers: {'Origin': 'http://example.com'},
      );
      expect(status, 403);
      expect(camera.poweredOn, isTrue);
    });
  });
}
