import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:gr2_emulator/gr2_emulator.dart';
import 'package:test/test.dart';

import '../httpd/support.dart' show resetSocket;
import 'e2e_support.dart';

const _cameraOptions = CameraOptions(
  accessPointStartDuration: Duration.zero,
  accessPointStopDuration: Duration.zero,
  mountDuration: Duration.zero,
  focusDuration: Duration(milliseconds: 2),
  shutterLag: Duration(milliseconds: 2),
  exposureDuration: Duration(milliseconds: 2),
  storeDuration: Duration(milliseconds: 2),
);
const _mediaOptions = MediaOptions(
  fullSizeDivisor: 32,
  viewLongEdge: 96,
  dngPreviewLongEdge: 96,
  movieViewLongEdge: 96,
  thumbnailWidth: 32,
  thumbnailHeight: 24,
);

/// [_cameraOptions] with a burst frame every 2 ms.
const _quickBurst = CameraOptions(
  accessPointStartDuration: Duration.zero,
  accessPointStopDuration: Duration.zero,
  mountDuration: Duration.zero,
  focusDuration: Duration(milliseconds: 2),
  shutterLag: Duration(milliseconds: 2),
  exposureDuration: Duration(milliseconds: 2),
  storeDuration: Duration(milliseconds: 2),
  continuousInterval: Duration(milliseconds: 2),
);

/// A started emulator and its control server, closed after the test.
Future<(Gr2Emulator, Gr2ControlServer)> _start({
  bool automaticStation = true,
  CameraOptions camera = _cameraOptions,
}) async {
  final emulator = Gr2Emulator(
    options: Gr2EmulatorOptions(
      camera: camera,
      media: _mediaOptions,
      generatedPictures: 0,
      automaticStation: automaticStation,
    ),
  );
  final server = Gr2ControlServer(emulator);
  addTearDown(emulator.close);
  addTearDown(server.close);
  await emulator.start();
  await server.start();
  return (emulator, server);
}

/// A raw control request: status, headers and decoded JSON body. [body]
/// is sent as it is, so it need not be valid JSON.
Future<(int, HttpHeaders, Map<String, dynamic>)> _raw(
  int port,
  String method,
  String path, {
  Map<String, String> headers = const {},
  String? body,
}) async {
  final client = HttpClient();
  try {
    final request = await client.openUrl(
      method,
      Uri.parse('http://127.0.0.1:$port$path'),
    );
    headers.forEach(request.headers.set);
    if (body != null) request.write(body);
    final response = await request.close();
    final answer =
        jsonDecode(await utf8.decodeStream(response)) as Map<String, dynamic>;
    return (response.statusCode, response.headers, answer);
  } finally {
    client.close(force: true);
  }
}

/// Sends one raw control request in [fragments], pausing between them so
/// the server has read each before the next arrives, and waits for both
/// every fragment to be sent and one complete answer, which may come
/// first. Returns the status, the lower-cased header block and the body.
Future<(int, String, String)> _rawFragments(
  int port,
  List<List<int>> fragments,
) async {
  final socket = await Socket.connect(InternetAddress.loopbackIPv4, port);
  final received = BytesBuilder(copy: false);
  final answer = Completer<(int, String, String)>();
  void parse({required bool closed}) {
    if (answer.isCompleted) return;
    final text = latin1.decode(received.toBytes());
    final split = text.indexOf('\r\n\r\n');
    final header = split < 0 ? '' : text.substring(0, split).toLowerCase();
    final length = RegExp(r'\r\ncontent-length: (\d+)').firstMatch(header);
    final body = split < 0 ? '' : text.substring(split + 4);
    if (length == null || body.length < int.parse(length[1]!)) {
      if (closed) answer.completeError(StateError('incomplete answer: $text'));
      return;
    }
    answer.complete((
      int.parse(header.substring('http/1.1 '.length, 'http/1.1 '.length + 3)),
      header,
      utf8.decode(latin1.encode(body)),
    ));
  }

  socket.listen(
    (data) {
      received.add(data);
      parse(closed: false);
    },
    onError: (Object error) {
      if (!answer.isCompleted) answer.completeError(error);
    },
    onDone: () => parse(closed: true),
  );
  Future<void> send() async {
    for (final (index, fragment) in fragments.indexed) {
      if (index > 0) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      socket.add(fragment);
      await socket.flush();
    }
  }

  try {
    final (_, result) = await (
      send(),
      answer.future,
    ).wait.timeout(const Duration(seconds: 5));
    return result;
  } finally {
    socket.destroy();
  }
}

/// A valid `battery` body of exactly [length] bytes, padded with spaces.
Uint8List _batteryBody(int length, int level) {
  final json = utf8.encode('{"level":$level}');
  return Uint8List(length)
    ..fillRange(0, length, 0x20)
    ..setAll(0, json);
}

List<int> _ascii(String text) => ascii.encode(text);

/// Connects to [port] and resets the connection (SO_LINGER 0, then close).
/// With [request] those bytes are sent first; without, the reset can
/// reach the server before it has accepted the connection or read from it.
Future<void> _reset(int port, {String? request}) async {
  final socket = await Socket.connect(InternetAddress.loopbackIPv4, port);
  if (request != null) {
    socket.write(request);
    await socket.flush();
  }
  resetSocket(socket);
}

void main() {
  test(
    'control survives camera shutdown and restarts on the same port',
    () async {
      final (emulator, server) = await _start();
      final originalPort = emulator.port;
      final off = await control(server.port, 'power-off');
      expect(off['accepted'], isTrue);
      expect((off['state'] as Map<String, dynamic>)['listening'], isFalse);
      await expectLater(
        Socket.connect('127.0.0.1', originalPort),
        throwsA(isA<SocketException>()),
      );
      expect((await control(server.port, 'power-off'))['accepted'], isFalse);
      expect(
        (await control(server.port, 'wifi', body: {'on': true}))['accepted'],
        isFalse,
      );
      expect((await control(server.port, 'power-on'))['accepted'], isTrue);
      expect((await control(server.port, 'power-on'))['accepted'], isFalse);
      await control(server.port, 'wifi', body: {'on': true});
      await until(() => emulator.isListening);
      expect(emulator.port, originalPort);
      expect((await cameraJson(originalPort, '/v1/ping'))['errCode'], 200);
      // gr2-emulator.md §4: repeating a `wifi` value answers true.
      expect(
        (await control(server.port, 'wifi', body: {'on': true}))['accepted'],
        isTrue,
      );
      expect(emulator.isListening, isTrue);

      await control(server.port, 'orientation', body: {'value': 6});
      expect(emulator.camera.properties.get(Gr2Property.orientation), 2);

      final bad = await control(
        server.port,
        'battery',
        body: {'level': 9},
        expectedStatus: 400,
      );
      expect(bad['error'], 'battery level must be 0..3');
    },
  );

  test(
    'manual association gates HTTP but not the testing control port',
    () async {
      final (emulator, server) = await _start(automaticStation: false);
      expect(emulator.isListening, isFalse);
      final joined = await control(
        server.port,
        'station-join',
        body: {'mac': Gr2Emulator.automaticStationMac},
      );
      expect(joined['accepted'], isTrue);
      expect(emulator.isListening, isTrue);
      expect((await cameraJson(emulator.port, '/v1/ping'))['errCode'], 200);
      final left = await control(
        server.port,
        'station-leave',
        body: {'mac': Gr2Emulator.automaticStationMac},
      );
      expect(left['accepted'], isTrue);
      expect(emulator.isListening, isFalse);
    },
  );

  test('removed and unknown actions are refused before the body', () async {
    final (_, server) = await _start();
    for (final action in ['effect', 'nfc', 'usb', 'reset', 'not-an-action']) {
      final client = HttpClient();
      try {
        final request = await client.postUrl(
          Uri.parse('http://127.0.0.1:${server.port}/actions/$action'),
        );
        request.write('not JSON');
        final response = await request.close();
        expect(response.statusCode, 404, reason: action);
        expect(jsonDecode(await utf8.decodeStream(response)), {
          'error': 'unknown action',
        }, reason: action);
      } finally {
        client.close(force: true);
      }
    }
  });

  test('unknown body fields are refused without acting', () async {
    final (emulator, server) = await _start();
    await control(server.port, 'power-off');
    final refused = await control(
      server.port,
      'power-on',
      body: {'playback': true},
      expectedStatus: 400,
    );
    expect(refused['error'], 'unknown power-on fields: playback');
    expect(emulator.camera.power.powered, isFalse);
    final typo = await control(
      server.port,
      'wifi',
      body: {'on': true, 'typo': 1},
      expectedStatus: 400,
    );
    expect(typo['error'], 'unknown wifi fields: typo');
  });

  test('state lists the retained fields only', () async {
    final (_, server) = await _start();
    final (status, _, state) = await _raw(server.port, 'GET', '/state');
    expect(status, 200);
    expect(state.keys.toSet(), {
      'powered',
      'wifiRequested',
      'accessPointUp',
      'webServiceRunning',
      'listening',
      'port',
      'ssid',
      'key',
      'channel',
      'stations',
      'properties',
      'card',
      'internal',
      'webApi',
    });
  });

  test('routes, methods and web pages are checked', () async {
    final (_, server) = await _start();
    final (getAction, getHeaders, getBody) = await _raw(
      server.port,
      'GET',
      '/actions/power-off',
    );
    expect(getAction, 405);
    expect(getHeaders.value(HttpHeaders.allowHeader), 'POST');
    expect(getBody, {'error': 'wrong method'});
    final (postState, postHeaders, _) = await _raw(
      server.port,
      'POST',
      '/state',
    );
    expect(postState, 405);
    expect(postHeaders.value(HttpHeaders.allowHeader), 'GET');
    final (unknown, _, unknownBody) = await _raw(server.port, 'GET', '/x');
    expect(unknown, 404);
    expect(unknownBody, {'error': 'unknown control route'});
    final (fromPage, _, pageBody) = await _raw(
      server.port,
      'POST',
      '/actions/power-off',
      headers: {'Origin': 'http://page.example'},
    );
    expect(fromPage, 403);
    expect(pageBody, {'error': 'requests from web pages are refused'});
    expect((await _raw(server.port, 'GET', '/state')).$3['powered'], isTrue);
  });

  test('a request with several Origin headers is refused as one', () async {
    final (_, server) = await _start();
    final (status, _, body) = await _rawFragments(server.port, [
      _ascii(
        'POST /actions/power-off HTTP/1.1\r\nHost: 127.0.0.1\r\n'
        'Origin: http://a.example\r\nOrigin: http://b.example\r\n'
        'Content-Length: 0\r\n\r\n',
      ),
    ]);
    expect(status, 403);
    expect(jsonDecode(body), {'error': 'requests from web pages are refused'});
    expect((await _raw(server.port, 'GET', '/state')).$3['powered'], isTrue);
  });

  test('property values must fit in 32 bits', () async {
    final (emulator, server) = await _start();
    final properties = emulator.camera.properties;
    final before = properties.getRaw(Gr2Property.av.id);
    for (final value in [-0x80000001, 0x100000000]) {
      final refused = await control(
        server.port,
        'property',
        body: {'name': 'PROPID_AV', 'value': value},
        expectedStatus: 400,
      );
      expect(refused, {'error': 'value exceeds 32 bits'}, reason: '$value');
      expect(properties.getRaw(Gr2Property.av.id), before, reason: '$value');
    }
    for (final (value, stored) in [
      (-0x80000000, -0x80000000),
      (0xffffffff, -1),
      (192, 192),
    ]) {
      final accepted = await control(
        server.port,
        'property',
        body: {'name': 'PROPID_AV', 'value': value},
      );
      expect(accepted['accepted'], isTrue, reason: '$value');
      expect(properties.getRaw(Gr2Property.av.id), stored, reason: '$value');
    }
  });

  test('unknown and removed property names are refused', () async {
    final (emulator, server) = await _start();
    Future<Map<String, dynamic>> state() async =>
        (await _raw(server.port, 'GET', '/state')).$3;
    final before = await state();
    for (final (name, reported) in [
      ('PROPID_AFL_STATUS', 'PROPID_AFL_STATUS'),
      ('connect_mode', 'CONNECT_MODE'),
      ('PROPID_NOT_A_PROPERTY', 'PROPID_NOT_A_PROPERTY'),
    ]) {
      final refused = await control(
        server.port,
        'property',
        body: {'name': name, 'value': 1},
        expectedStatus: 400,
      );
      expect(refused, {'error': 'unknown property $reported'}, reason: name);
    }
    expect(await state(), before);
    // The PROPID_ prefix and upper case are optional.
    final properties = emulator.camera.properties;
    expect(properties.getRaw(Gr2Property.av.id), isNot(160));
    await control(server.port, 'property', body: {'name': 'av', 'value': 160});
    expect(properties.getRaw(Gr2Property.av.id), 160);
  });

  test('byte properties take Latin-1 text below their capacity', () async {
    final (emulator, server) = await _start();
    final properties = emulator.camera.properties;
    Future<void> refused(String name, Object? value, String error) async {
      final answer = await control(
        server.port,
        'property',
        body: {'name': name, 'value': value},
        expectedStatus: 400,
      );
      expect(answer, {'error': error}, reason: '$name $value');
    }

    // Nine four-byte slots: 35 bytes and the closing NUL.
    final longest = '${'S' * 34}é';
    final accepted = await control(
      server.port,
      'property',
      body: {'name': 'PROPID_WIFI_SSID', 'value': longest},
    );
    expect(accepted['accepted'], isTrue);
    expect(properties.getString(Gr2Property.wifiSsid), longest);
    for (final text in ['S' * 36, 'Ā_AP']) {
      await refused(
        'PROPID_WIFI_SSID',
        text,
        'text exceeds the byte property capacity',
      );
    }
    for (final (name, value) in [
      ('PROPID_AV', '160'),
      ('PROPID_WIFI_SSID', 1.5),
      ('PROPID_WIFI_SSID', true),
      ('PROPID_WIFI_SSID', null),
    ]) {
      await refused(
        name,
        value,
        'expected integer, or text for a byte property',
      );
    }
    expect(properties.getString(Gr2Property.wifiSsid), longest);
    expect(properties.getRaw(Gr2Property.av.id), isNot(160));
  });

  test('a body that is not a JSON object is refused', () async {
    final (emulator, server) = await _start();
    for (final body in ['[]', '"on"', 'null', '{"on": false']) {
      final (status, _, answer) = await _raw(
        server.port,
        'POST',
        '/actions/wifi',
        body: body,
      );
      expect(status, 400, reason: body);
      expect(
        answer['error'],
        body.startsWith('{') ? isA<String>() : 'expected a JSON object',
        reason: body,
      );
    }
    expect(emulator.camera.power.accessPointRequested, isTrue);
  });

  test('fields of the wrong type are refused without acting', () async {
    final (_, server) = await _start();
    Future<Map<String, dynamic>> state() async =>
        (await _raw(server.port, 'GET', '/state')).$3;
    final before = await state();
    for (final (action, body, error) in [
      ('wifi', {'on': 'false'}, 'on must be a boolean'),
      ('card-protect', {'on': 1}, 'on must be a boolean'),
      ('mode', {'value': 6}, 'value must be a string'),
      ('screen', <String, Object?>{}, 'value must be a string'),
      ('shutter', {'state': true}, 'state must be a string'),
      ('property', {'name': 5, 'value': 1}, 'name must be a string'),
      ('battery', {'level': '0'}, 'level must be an integer'),
      ('battery', {'level': 0.5}, 'level must be an integer'),
      ('orientation', {'value': null}, 'value must be an integer'),
      ('internal-memory', {'usedBytes': 1.0}, 'usedBytes must be an integer'),
      ('station-leave', {'mac': 2}, 'mac must be a string'),
    ]) {
      final refused = await control(
        server.port,
        action,
        body: body,
        expectedStatus: 400,
      );
      expect(refused, {'error': error}, reason: '$action $body');
    }
    expect(await state(), before);
  });

  test('bad values for an action are refused without acting', () async {
    final (emulator, server) = await _start();
    final camera = emulator.camera;
    final capacity = camera.storages.internal.capacityBytes;
    Future<Map<String, dynamic>> state() async =>
        (await _raw(server.port, 'GET', '/state')).$3;
    final before = await state();
    for (final (action, body, error) in [
      ('mode', {'value': 'scene'}, 'unknown exposure mode SCENE'),
      ('screen', {'value': 'menu'}, 'screen must be shooting or playback'),
      ('shutter', {'state': 'press'}, 'shutter must be half, full or release'),
      for (final value in [0, 2, 4, 5, 7, 9])
        ('orientation', {'value': value}, 'orientation must be 1, 3, 6 or 8'),
      for (final used in [-1, capacity + 1])
        (
          'internal-memory',
          {'usedBytes': used},
          'usedBytes must fit internal memory',
        ),
      for (final mac in [
        '00:00:5E:00:53:3',
        '00-00-5E-00-53-03',
        '00:00:5E:00:53:0G',
        '00:00:5E:00:53:03:',
      ])
        ('station-join', {'mac': mac}, 'expected colon-separated MAC address'),
      (
        'station-leave',
        {'mac': '0000.5E00.5302'},
        'expected colon-separated MAC address',
      ),
    ]) {
      final refused = await control(
        server.port,
        action,
        body: body,
        expectedStatus: 400,
      );
      expect(refused, {'error': error}, reason: '$action $body');
    }
    expect(await state(), before);

    // The bounds of internal memory and lower-case MACs are accepted.
    for (final used in [capacity, 0]) {
      await control(server.port, 'internal-memory', body: {'usedBytes': used});
      expect(camera.storages.internal.usedBytes, used);
    }
    final joined = await control(
      server.port,
      'station-join',
      body: {'mac': '00:00:5e:00:53:0a'},
    );
    expect(joined['accepted'], isTrue);
    expect(camera.power.stations, contains('00:00:5E:00:53:0A'));
    final left = await control(
      server.port,
      'station-leave',
      body: {'mac': '00:00:5e:00:53:0a'},
    );
    expect(left['accepted'], isTrue);
    expect(camera.power.stations, isNot(contains('00:00:5E:00:53:0A')));
  });

  test('mode names and orientation values set their properties', () async {
    final (_, server) = await _start();
    Future<Object?> property(String action, Object value, String name) async {
      final answer = await control(server.port, action, body: {'value': value});
      expect(answer['accepted'], isTrue, reason: '$action $value');
      final state = answer['state'] as Map<String, dynamic>;
      return (state['properties'] as Map<String, dynamic>)[name];
    }

    // Each step changes the value; names are matched in any case.
    for (final (name, value) in [
      ('M', ShootingMode.m),
      ('tav', ShootingMode.tav),
      ('TV', ShootingMode.tv),
      ('Av', ShootingMode.av),
      ('p', ShootingMode.p),
      ('AUTO', ShootingMode.auto),
      ('MOVIE', ShootingMode.movie),
    ]) {
      expect(
        await property('mode', name, 'PROPID_SHOOTING_MODE'),
        value,
        reason: name,
      );
    }
    for (final (exif, value) in [
      (3, Orientation.rotated3),
      (8, Orientation.rotated8),
      (6, Orientation.rotated6),
      (1, Orientation.level),
    ]) {
      expect(
        await property('orientation', exif, 'PROPID_ORIENTATION'),
        value,
        reason: '$exif',
      );
    }
  });

  test('shutter and add-picture store generated pictures', () async {
    final (emulator, server) = await _start();
    DcfDatabase database() => emulator.camera.storages.database;
    await control(server.port, 'add-picture');
    // Stored before the answer: no shutter timing applies.
    expect(database().count, 1);

    await control(server.port, 'screen', body: {'value': 'playback'});
    expect(emulator.camera.inPlayback, isTrue);
    await control(server.port, 'shutter', body: {'state': 'half'});
    expect(emulator.camera.inShooting, isTrue);
    await control(server.port, 'shutter', body: {'state': 'full'});
    await until(() => database().count == 2);
    await control(server.port, 'shutter', body: {'state': 'release'});
    expect(fileCount(await cameraJson(emulator.port, '/v1/photos')), 2);
    final full = await cameraRequest(emulator.port, '/v1/photos/latest');
    expect(full.body.take(2), [0xff, 0xd8]);
  });

  test(
    'screen switches only between the shooting and playback screens',
    () async {
      final (emulator, server) = await _start();
      final camera = emulator.camera;
      Future<bool?> screen(String value) async =>
          (await control(
                server.port,
                'screen',
                body: {'value': value},
              ))['accepted']
              as bool?;

      expect(await screen('playback'), isTrue);
      expect(camera.inPlayback, isTrue);
      expect(await screen('shooting'), isTrue);
      expect(camera.inShooting, isTrue);
      // Values are matched in lower case only.
      for (final value in ['Playback', 'SHOOTING']) {
        final refused = await control(
          server.port,
          'screen',
          body: {'value': value},
          expectedStatus: 400,
        );
        expect(refused, {'error': 'screen must be shooting or playback'});
      }
      expect(camera.inShooting, isTrue);
      // A recording movie is neither screen: nothing changes.
      camera.properties.set(Gr2Property.systemMode, SystemMode.movie);
      expect(await screen('playback'), isFalse);
      expect(camera.inMovie, isTrue);
      camera.properties.set(Gr2Property.systemMode, SystemMode.shooting);
      await control(server.port, 'power-off');
      expect(await screen('shooting'), isFalse);
      expect(camera.power.powered, isFalse);
    },
  );

  test(
    'each add-picture stores exactly one picture, whatever the drive',
    () async {
      final (emulator, server) = await _start(camera: _quickBurst);
      final camera = emulator.camera;
      final stored = <StorageChange>[];
      final watch = camera.changes.listen((event) {
        if (event is StorageChange) stored.add(event);
      });
      addTearDown(watch.cancel);
      camera.properties.set(Gr2Property.contMode, ContMode.continuous);
      await Future.wait([
        control(server.port, 'add-picture'),
        control(server.port, 'add-picture'),
      ]);
      expect(camera.storages.database.count, 2);
      expect(stored, hasLength(2));
      // A held or queued shutter would continue the burst every
      // continuousInterval, here 2 ms.
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(camera.capture.busy, isFalse);
      expect(camera.storages.database.count, 2);
      final photos = await cameraJson(emulator.port, '/v1/photos');
      expect(fileCount(photos), 2);
    },
  );

  test('add-picture refuses when off or when the medium refuses', () async {
    final (emulator, server) = await _start();
    final storages = emulator.camera.storages;
    Future<void> refused(String reason) async {
      final answer = await control(
        server.port,
        'add-picture',
        expectedStatus: HttpStatus.conflict,
      );
      expect(answer['error'], 'add-picture refused: $reason');
    }

    await control(server.port, 'card-protect', body: {'on': true});
    await refused('writeProtected');
    await control(server.port, 'card-protect', body: {'on': false});
    expect(storages.database.count, 0);

    await control(server.port, 'card-remove');
    await until(() => storages.databaseReady);
    await control(
      server.port,
      'internal-memory',
      body: {'usedBytes': storages.internal.capacityBytes},
    );
    await refused('full');
    expect(storages.database.count, 0);
    await control(server.port, 'internal-memory', body: {'usedBytes': 0});

    Future<void> dcfReady(int value) => control(
      server.port,
      'property',
      body: {'name': 'DCF_READY', 'value': value},
    );
    await dcfReady(0);
    await refused('notReady');
    expect(storages.database.count, 0);
    await dcfReady(1);

    // A bulb exposure held open has claimed room until the release
    // stores it, so the refusal cannot race a 2 ms store.
    final capture = emulator.camera.capture;
    emulator.camera.properties
      ..set(Gr2Property.shootingMode, ShootingMode.m)
      ..set(Gr2Property.tv, TvValue.bulb);
    await control(server.port, 'shutter', body: {'state': 'full'});
    await until(() => capture.busy);
    await refused('capturing');
    await control(server.port, 'shutter', body: {'state': 'release'});
    await until(() => storages.database.count == 1 && !capture.busy);

    await control(server.port, 'power-off');
    await refused('cameraOff');
    await control(server.port, 'power-on');
    await until(() => storages.databaseReady);
    await control(server.port, 'add-picture');
    expect(storages.database.count, 2);
  });

  test('shutter release leaves a movie running until a second press', () async {
    final (emulator, server) = await _start();
    final capture = emulator.camera.capture;
    await control(server.port, 'mode', body: {'value': 'MOVIE'});
    await control(server.port, 'shutter', body: {'state': 'full'});
    await until(() => capture.recording);
    await control(server.port, 'shutter', body: {'state': 'release'});
    // Longer than every 2 ms capture timer of [_cameraOptions].
    await Future<void>.delayed(const Duration(milliseconds: 5));
    expect(capture.recording, isTrue);
    await control(server.port, 'shutter', body: {'state': 'full'});
    await until(() => !capture.recording);
    await control(server.port, 'shutter', body: {'state': 'release'});
    await until(() => emulator.camera.storages.database.count == 1);
  });

  test('card actions report whether they changed the slot', () async {
    final (emulator, server) = await _start();
    expect((await control(server.port, 'card-insert'))['accepted'], isFalse);
    final protect = await control(
      server.port,
      'card-protect',
      body: {'on': true},
    );
    expect(protect['accepted'], isTrue);
    expect(emulator.camera.storages.card!.writeProtected, isTrue);
    expect((await control(server.port, 'card-remove'))['accepted'], isTrue);
    expect((await control(server.port, 'card-remove'))['accepted'], isFalse);
    final noCard = await control(
      server.port,
      'card-protect',
      body: {'on': false},
    );
    expect(noCard['accepted'], isFalse);
    expect((await control(server.port, 'card-insert'))['accepted'], isTrue);
    expect(emulator.camera.storages.card, isNotNull);
  });

  test('card-insert reinserts the original card and its pictures', () async {
    final (emulator, server) = await _start();
    final storages = emulator.camera.storages;
    await control(server.port, 'add-picture');
    await control(server.port, 'add-picture');
    final before = await cameraJson(emulator.port, '/v1/photos');
    expect(fileCount(before), 2);
    await control(server.port, 'card-protect', body: {'on': true});

    await control(server.port, 'card-remove');
    await until(() => storages.databaseReady);
    // The internal memory, now in use, holds nothing.
    expect(fileCount(await cameraJson(emulator.port, '/v1/photos')), 0);

    expect((await control(server.port, 'card-insert'))['accepted'], isTrue);
    await until(() => storages.databaseReady);
    expect(await cameraJson(emulator.port, '/v1/photos'), before);
    expect(storages.card!.writeProtected, isTrue);
  });

  test('internal-memory rewrites the remain of in without a card', () async {
    final (emulator, server) = await _start();
    final storages = emulator.camera.storages;
    await control(server.port, 'card-remove');
    await until(() => storages.databaseReady);
    Future<int> remain() async {
      final props = await cameraJson(emulator.port, '/v1/props');
      final internal = (props['storages'] as List<dynamic>)
          .cast<Map<String, dynamic>>()
          .singleWhere((storage) => storage['name'] == 'in');
      return internal['remain'] as int;
    }

    final capacity = storages.internal.capacityBytes;
    final frame = storages.frameBytes;
    expect(await remain(), capacity ~/ frame);
    // Room for exactly two pictures of the current format.
    await control(
      server.port,
      'internal-memory',
      body: {'usedBytes': capacity - 2 * frame},
    );
    expect(await remain(), 2);
    await control(server.port, 'internal-memory', body: {'usedBytes': 0});
    expect(await remain(), capacity ~/ frame);
  });

  group('control body limit', () {
    const limit = 65536;
    const head =
        'POST /actions/battery HTTP/1.1\r\n'
        'Host: 127.0.0.1\r\nConnection: close\r\n';

    /// A Content-Length request split at [cuts] body offsets. [declared]
    /// announces more than is sent, leaving the body unfinished.
    List<List<int>> sized(Uint8List body, List<int> cuts, {int? declared}) {
      final bounds = [0, ...cuts, body.length];
      return [
        _ascii('${head}Content-Length: ${declared ?? body.length}\r\n\r\n'),
        for (var i = 0; i + 1 < bounds.length; i++)
          body.sublist(bounds[i], bounds[i + 1]),
      ];
    }

    /// A chunked request with chunks of [sizes] bytes, each chunk and the
    /// terminator sent as separate fragments, the first chunk split.
    /// Without [terminate] the body never ends.
    List<List<int>> chunked(
      Uint8List body,
      List<int> sizes, {
      bool terminate = true,
    }) {
      final fragments = <List<int>>[
        _ascii('${head}Transfer-Encoding: chunked\r\n\r\n'),
      ];
      var offset = 0;
      for (final (index, size) in sizes.indexed) {
        final data = body.sublist(offset, offset + size);
        offset += size;
        final prefix = _ascii('${size.toRadixString(16)}\r\n');
        if (index == 0) {
          fragments
            ..add([...prefix, ...data.sublist(0, size ~/ 2)])
            ..add([...data.sublist(size ~/ 2), ..._ascii('\r\n')]);
        } else {
          fragments.add([...prefix, ...data, ..._ascii('\r\n')]);
        }
      }
      expect(offset, body.length);
      return terminate ? (fragments..add(_ascii('0\r\n\r\n'))) : fragments;
    }

    for (final (name, request) in <(String, List<List<int>> Function())>[
      (
        'Content-Length 65,537 split after 65,536 bytes',
        () => sized(_batteryBody(limit + 1, 1), [limit]),
      ),
      (
        'Content-Length 70,000 in four fragments',
        () => sized(_batteryBody(70000, 1), [20000, 40000, 66000]),
      ),
      (
        'chunked 80,000 bytes',
        () => chunked(_batteryBody(80000, 1), [40000, 30000, 10000]),
      ),
      (
        'chunked 65,537 bytes',
        () => chunked(_batteryBody(limit + 1, 1), [limit, 1]),
      ),
      // The client waits for the answer without sending the rest.
      (
        'Content-Length 100,000 with 65,537 bytes sent',
        () => sized(_batteryBody(limit + 1, 1), [limit], declared: 100000),
      ),
      (
        'unterminated chunked 80,000 bytes',
        () => chunked(_batteryBody(80000, 1), [40000, 40000], terminate: false),
      ),
    ]) {
      test('$name gets the complete 413 answer without acting', () async {
        final (emulator, server) = await _start();
        final battery = emulator.camera.properties.get(
          Gr2Property.batteryLevel,
        );
        final (status, header, body) = await _rawFragments(
          server.port,
          request(),
        );
        expect(status, 413);
        expect(header, contains('\r\ncontent-type: application/json'));
        expect(body, '{"error":"control body exceeds 65536 bytes"}');
        expect(
          emulator.camera.properties.get(Gr2Property.batteryLevel),
          battery,
        );
        expect((await _raw(server.port, 'GET', '/state')).$1, 200);
      });
    }

    for (final (name, request) in <(String, List<List<int>> Function())>[
      (
        'Content-Length 65,536 in fragments',
        () => sized(_batteryBody(limit, 1), [1000, limit - 1]),
      ),
      (
        'chunked 65,536 bytes',
        () => chunked(_batteryBody(limit, 1), [40000, limit - 40000]),
      ),
    ]) {
      test('$name is accepted', () async {
        final (emulator, server) = await _start();
        final (status, _, body) = await _rawFragments(server.port, request());
        expect(status, 200);
        expect((jsonDecode(body) as Map<String, dynamic>)['accepted'], isTrue);
        expect(emulator.camera.properties.get(Gr2Property.batteryLevel), 1);
      });
    }
  });

  group('control listener lifecycle', () {
    /// A loopback port that was free a moment ago.
    Future<int> freePort() async {
      final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = socket.port;
      await socket.close();
      return port;
    }

    Future<void> expectClosed(int port) => expectLater(
      Socket.connect(InternetAddress.loopbackIPv4, port),
      throwsA(isA<SocketException>()),
    );

    test('close during start releases the pending listener', () async {
      final emulator = Gr2Emulator(
        options: const Gr2EmulatorOptions(generatedPictures: 0),
      );
      addTearDown(emulator.close);
      final server = Gr2ControlServer(emulator);
      addTearDown(server.close);
      final port = await freePort();
      final pending = expectLater(server.start(port: port), throwsStateError);
      await server.close();
      await pending;
      expect(server.port, 0);
      await expectClosed(port);
    });

    test('a start overlapping another is refused', () async {
      final emulator = Gr2Emulator(
        options: const Gr2EmulatorOptions(generatedPictures: 0),
      );
      addTearDown(emulator.close);
      final server = Gr2ControlServer(emulator);
      addTearDown(server.close);
      final port = await freePort();
      final first = server.start(port: port);
      await expectLater(server.start(), throwsStateError);
      await first;
      expect(server.port, port);
      await server.close();
      expect(server.port, 0);
      await expectClosed(port);
    });
  });

  test('clients that reset the connection leave both listeners up', () async {
    // Without containment, the control listener's accept path throws
    // (TCP_NODELAY on a reset socket gives EINVAL on macOS) and the error
    // reaches the zone that started the listener.
    final (emulator, server) = await _start();
    const partial =
        'POST /actions/battery HTTP/1.1\r\nHost: localhost\r\n'
        'Content-Length: 100\r\n\r\n{"level":0}';
    for (var round = 0; round < 40; round++) {
      await (
        _reset(server.port),
        _reset(server.port, request: partial),
        _reset(emulator.port),
        _reset(emulator.port, request: 'GET /v1/pi'),
      ).wait;
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
    final (status, _, state) = await _raw(server.port, 'GET', '/state');
    expect(status, 200);
    expect(state['powered'], isTrue);
    expect((await cameraJson(emulator.port, '/v1/ping'))['errCode'], 200);
    // The listener is released: its port can be bound again.
    final port = server.port;
    await server.close();
    await (await ServerSocket.bind(InternetAddress.loopbackIPv4, port)).close();
  });
}
