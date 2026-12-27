import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:gr_fake_camera/gr_fake_camera.dart';
import 'package:gr_protocol/gr_protocol.dart';
import 'package:test/test.dart';

import '../support.dart';
import 'remote_support.dart';

void main() {
  Future<VirtualCamera> startProgram(
    FakeCameraConfig config, {
    int port = 0,
  }) async {
    final program = await VirtualCamera.start(config, port: port);
    addTearDown(program.close);
    return program;
  }

  Future<RemoteFakeCamera> link(Uri address) async {
    final phone = await RemoteFakeCamera.connect(address);
    addTearDown(phone.close);
    return phone;
  }

  Future<BleConnection> connect(RemoteFakeCamera phone) =>
      phone.transport.connect(
        const FakeCameraConfig().deviceId,
        timeout: const Duration(seconds: 5),
      );

  Future<void> pair(BleConnection connection) => connection.pair(
    probeServiceUuid: GrBleCatalog.batteryLevel.service.uuid,
    probeCharacteristicUuid: GrBleCatalog.batteryLevel.uuid,
    timeout: const Duration(seconds: 30),
  );

  Future<void> join(RemoteFakeCamera phone) => phone.wifi.join(
    ssid: const FakeCameraConfig().ssid,
    passphrase: const FakeCameraConfig().passphrase,
    security: WifiSecurity.wpa2,
    timeout: const Duration(seconds: 30),
  );

  /// Waits until [phone] has linked to a program again by itself.
  Future<void> linkedAgain(RemoteFakeCamera phone) async {
    final watch = Stopwatch()..start();
    while (await phone.transport.adapterState() != BleAdapterState.poweredOn) {
      if (watch.elapsed > const Duration(seconds: 5)) fail('no link again');
      await Future<void>.delayed(ms(2));
    }
  }

  Matcher failsWith(BleErrorCode code) =>
      throwsA(isA<BleException>().having((e) => e.code, 'code', code));

  group('a whole session', () {
    late VirtualCamera program;
    late RemoteFakeCamera phone;
    late GrSession session;

    Future<void> start(FakeCameraConfig config) async {
      program = await startProgram(config);
      phone = await link(program.address);
    }

    Future<void> startSession() async {
      session = remoteSession(phone);
      addTearDown(session.close);
      await session.connect(deviceId: program.camera.config.deviceId);
      expect(session.phase, GrSessionPhase.connected);
    }

    test('pairs, connects, downloads, hears of changes, and comes back after '
        'the camera was turned off', () async {
      await start(
        fastConfig(
          executePairingOpen: true,
          autoConfirmPairing: ms(10),
          httpNeedsWifi: true,
        ),
      );
      final camera = program.camera;
      final pairing = await pairCamera(
        phone.transport,
        clientName: 'GR Photo Test',
        scanTimeout: const Duration(seconds: 5),
      );
      await pairing.client.connection.disconnect();
      expect(pairing.camera.serialNumber, '1234567');
      expect(camera.registeredClientName, 'GR Photo Test');
      expect(await httpAnswers(camera.httpPort!), isFalse);

      await startSession();
      expect(camera.wifiJoined, isTrue);
      expect(await httpAnswers(camera.httpPort!), isTrue);
      expect(session.props!.model, 'RICOH GR IV');

      final photo = camera.photos.first;
      final folder = await Directory.systemTemp.createTemp('virtual-camera');
      addTearDown(() => folder.delete(recursive: true));
      final file = File('${folder.path}/${photo.file}');
      await session.http!.downloadToFile(photo.path, file);
      expect(
        await file.readAsBytes(),
        await syntheticMedia()(photo, GrImageSize.full),
      );

      final level = session.ble!
          .watch(GrBleCatalog.batteryLevel)
          .firstWhere((n) => n.decoded.value!.level != 82);
      final added = session.changes!.waitFor<GrStorageChange>(
        (change) => change.action == 'add',
        timeout: const Duration(seconds: 5),
      );
      // Answered after the subscription has reached the camera.
      await session.ble!.connection.read(
        GrBleCatalog.batteryLevel.service.uuid,
        GrBleCatalog.batteryLevel.uuid,
      );
      camera.battery = 35;
      final taken = camera.takePicture()!;
      expect((await level).decoded.value!.level, 35);
      expect((await added)!.path, taken.path);

      camera.poweredOn = false;
      await until(() => session.phase != GrSessionPhase.connected);
      expect(await httpAnswers(camera.httpPort!), isFalse);
      await session.close();
      camera.poweredOn = true;
      await startSession();
    });

    test('is lost out of range and can start again back in range', () async {
      await start(fastConfig(bonded: true, httpNeedsWifi: true));
      await startSession();
      program.camera.inRange = false;
      await until(() => session.phase == GrSessionPhase.lost);
      expect(program.camera.wifiJoined, isFalse);
      expect(program.camera.linkCount, 0);
      await session.close();

      program.camera.inRange = true;
      await startSession();
    });

    test('recovers its Wi-Fi after the camera dropped it', () async {
      await start(fastConfig(bonded: true, httpNeedsWifi: true));
      await startSession();
      final recovered = expectLater(
        session.events.map((e) => e.phase),
        emitsInOrder([
          emitsThrough(GrSessionPhase.recovering),
          emitsThrough(GrSessionPhase.connected),
        ]),
      );
      program.camera.dropWifi();
      await recovered;
      expect(program.camera.wifiJoined, isTrue);
    });
  });

  test(
    'without httpNeedsWifi HTTP answers a phone that has not joined',
    () async {
      final program = await startProgram(fastConfig());
      expect(await httpAnswers(program.camera.httpPort!), isTrue);
    },
  );

  test('leaving the Wi-Fi ends the change socket when HTTP needs it', () async {
    final program = await startProgram(fastConfig(httpNeedsWifi: true));
    final phone = await link(program.address);
    program.camera.turnOnWifi();
    await join(phone);
    final http = phone.httpClient('192.168.0.1', null);
    addTearDown(() => http.close(force: true));
    final changes = await WebSocket.connect(
      'ws://${http.host}:${http.port}/v1/changes',
    );
    addTearDown(changes.close);
    await phone.wifi.leave();
    await changes.drain<void>().timeout(const Duration(seconds: 5));
  });

  test('when the program stops everything open fails, and works again with '
      'the next one', () async {
    final first = await VirtualCamera.start(
      fastConfig(executePairingOpen: true),
    );
    addTearDown(first.close);
    final phone = await link(first.address);
    final connection = await connect(phone);
    first.camera.turnOnWifi();
    await join(phone);
    const dis = GrBleCatalog.disModelNumber;
    final open = Future.wait([
      expectLater(pair(connection), failsWith(BleErrorCode.notConnected)),
      expectLater(
        phone.transport.scan(),
        emitsInOrder([
          emitsThrough(
            emitsError(
              isA<BleException>().having(
                (e) => e.code,
                'code',
                BleErrorCode.poweredOff,
              ),
            ),
          ),
          emitsDone,
        ]),
      ),
      expectLater(phone.wifi.lost, emits(anything)),
      expectLater(
        connection.disconnected.then((why) => why.requested),
        completion(isFalse),
      ),
    ]);
    await until(() => first.camera.pairingPending);

    await first.link.close();
    await open;
    expect(await phone.transport.adapterState(), BleAdapterState.poweredOff);
    await expectLater(connect(phone), failsWith(BleErrorCode.poweredOff));
    await expectLater(
      connection.read(dis.service.uuid, dis.uuid),
      failsWith(BleErrorCode.notConnected),
    );
    await expectLater(join(phone), throwsA(isA<FakeWifiException>()));
    expect(await phone.wifi.currentSsid(), isNull);
    await phone.wifi.leave();
    await connection.disconnect();
    await phone.transport.close();
    await first.camera.close();

    final second = await startProgram(fastConfig(), port: first.port);
    await linkedAgain(phone);
    final again = await connect(phone);
    expect(
      utf8.decode(await again.read(dis.service.uuid, dis.uuid)),
      'RICOH GR IV',
    );
    expect(phone.httpClient('192.168.0.1', null).port, second.camera.httpPort);
    // The old connection is not the new one.
    await expectLater(
      connection.read(dis.service.uuid, dis.uuid),
      failsWith(BleErrorCode.notConnected),
    );
  });

  test(
    'a phone that goes takes its links, pairing and Wi-Fi with it',
    () async {
      final program = await startProgram(fastConfig(executePairingOpen: true));
      final camera = program.camera..turnOnWifi();
      final phone = await link(program.address);
      final pairing = expectLater(
        connect(phone).then(pair),
        failsWith(BleErrorCode.notConnected),
      );
      await join(phone);
      await until(() => camera.pairingPending);

      await phone.close();
      await pairing;
      await until(() => !program.link.clientConnected);
      expect(camera.linkCount, 0);
      expect(camera.wifiJoined, isFalse);
      await until(() => !camera.executePairingOpen);
      expect(camera.bonded, isFalse);
    },
  );

  test("a Mac's setting is put back when the app goes, and stays on with its "
      'note when the root process was killed first', () async {
    final program = await startProgram(fastConfig());
    final camera = program.camera;
    Future<PairingSettingHold> turnOn(RemoteFakeCamera mac) async {
      await mac.pairingSetting.setRecord(
        const PairingSettingRecord(previous: null),
      );
      return await mac.pairingSetting.turnOn();
    }

    final first = await link(program.address);
    final hold = await turnOn(first);
    await first.close();
    await hold.ended;
    await until(() => !camera.holdsPairingSetting);
    expect(camera.pairingSettingValue, isNull);

    final second = await link(program.address);
    await turnOn(second);
    camera.endPairingSettingHold(restores: false);
    await second.close();
    final third = (await link(program.address)).pairingSetting;
    expect(await third.value(), PairingSetting.on);
    expect(await third.record(), const PairingSettingRecord(previous: null));
  });

  test('a connect and a join that finish after their phone has gone are '
      'undone', () async {
    final program = await startProgram(
      fastConfig(connectDelay: ms(100), joinDelay: ms(50)),
    );
    final camera = program.camera..turnOnWifi();
    final gone = await link(program.address);
    unawaited(expectLater(connect(gone), throwsA(isA<BleException>())));
    unawaited(expectLater(join(gone), throwsA(isA<FakeWifiException>())));
    await until(() => program.log.any((line) => line.startsWith('join')));
    await gone.close();

    // Takes as long as the first phone's connect, and began later.
    await connect(await link(program.address));
    expect(camera.linkCount, 1);
    expect(camera.wifiJoined, isFalse);
  });

  test('a second phone replaces the first, which stays away', () async {
    final program = await startProgram(fastConfig());
    final first = await link(program.address);
    final connection = await connect(first);
    final second = await link(program.address);
    expect((await connection.disconnected).requested, isFalse);
    expect(program.camera.linkCount, 0);
    expect(program.log, contains('phone replaced by a new one'));

    // The second phone links to the next program by itself, by which time
    // the first would have too: it lost its link earlier.
    await program.close();
    final next = await startProgram(fastConfig(), port: program.port);
    await linkedAgain(second);
    expect(next.log, ['phone linked']);
    expect(await first.transport.adapterState(), BleAdapterState.poweredOff);
  });

  test('a replaced phone that has not noticed yet changes nothing', () async {
    final program = await startProgram(fastConfig());
    final old = await WebSocket.connect('${program.address}');
    final gone = Completer<void>();
    // Reads nothing, so it doesn't learn that it was replaced.
    final reading = old.listen((_) {}, onDone: gone.complete)..pause();
    addTearDown(reading.cancel);
    final phone = await link(program.address);
    final connection = await connect(phone);
    program.camera.turnOnWifi();
    await join(phone);

    old
      ..add(jsonEncode({'id': 1, 'op': 'leave'}))
      ..add(jsonEncode({'id': 2, 'op': 'close'}));
    reading.resume();
    await gone.future;
    await connection.discover();
    expect(program.camera.wifiJoined, isTrue);
    expect(program.camera.linkCount, 1);
  });

  test('no program: connecting throws', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = server.port;
    await server.close();
    await expectLater(
      RemoteFakeCamera.connect(Uri.parse('ws://127.0.0.1:$port')),
      throwsA(isA<IOException>()),
    );
  });

  group('messages', () {
    /// A camera program that greets with [greeting] and hands each request
    /// to [onRequest].
    Future<Uri> scripted(
      Object greeting, [
      void Function(WebSocket socket, Map<String, Object?> request)? onRequest,
    ]) async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.transform(WebSocketTransformer()).listen((socket) {
        addTearDown(socket.close);
        socket
          ..add(jsonEncode(greeting))
          ..listen((data) {
            final request = jsonDecode(data as String) as Map<String, Object?>;
            onRequest?.call(socket, request);
          });
      });
      return Uri.parse('ws://127.0.0.1:${server.port}');
    }

    const hello = {
      'hello': {'version': 2, 'httpPort': 8091},
    };

    test('the camera greets with its version and HTTP port', () async {
      final program = await startProgram(fastConfig());
      final socket = await WebSocket.connect('${program.address}');
      addTearDown(socket.close);
      expect(jsonDecode(await socket.first as String), {
        'hello': {'version': 2, 'httpPort': program.camera.httpPort},
      });
    });

    test('a greeting of another version is refused by name', () async {
      final address = await scripted({
        'hello': {'version': 1, 'httpPort': 8091},
      });
      await expectLater(
        RemoteFakeCamera.connect(address),
        throwsA(
          isA<RemoteCameraException>().having(
            (e) => e.message,
            'message',
            contains('version 1'),
          ),
        ),
      );
    });

    test('closed while it links again, the phone stays away', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final sockets = StreamIterator(server.transform(WebSocketTransformer()));
      final connecting = link(Uri.parse('ws://127.0.0.1:${server.port}'));
      await sockets.moveNext();
      sockets.current.add(jsonEncode(hello));
      final phone = await connecting;
      await sockets.current.close();

      await sockets.moveNext();
      await phone.close();
      final late = sockets.current..add(jsonEncode(hello));
      await late.drain<void>();
      // It would try after a second.
      await expectLater(
        sockets.moveNext().timeout(const Duration(milliseconds: 1500)),
        throwsA(isA<TimeoutException>()),
      );
    });

    test('a scan starts and stops once', () async {
      final requests = <Map<String, Object?>>[];
      final phone = await link(
        await scripted(hello, (socket, request) {
          requests.add(request);
          socket.add(jsonEncode({'id': request['id'], 'result': null}));
        }),
      );
      final scan = phone.transport.scan(serviceUuids: ['1800']);
      expect(requests, isEmpty);
      final listening = scan.listen((_) {});
      await phone.wifi.currentSsid();
      await listening.cancel();
      await phone.wifi.currentSsid();
      expect(requests, [
        {
          'id': 1,
          'op': 'scan',
          'serviceUuids': ['1800'],
          'rate': null,
        },
        {'id': 2, 'op': 'currentSsid'},
        {'id': 3, 'op': 'cancel', 'stream': 1},
        {'id': 4, 'op': 'currentSsid'},
      ]);
    });

    test('a link that drops right after connect was answered is a connection '
        'that went down', () async {
      final phone = await link(
        await scripted(hello, (socket, request) {
          final id = request['id'];
          socket
            ..add(
              jsonEncode({
                'id': id,
                'result': {'connection': id, 'maximumWriteLength': null},
              }),
            )
            ..add(
              jsonEncode({
                'event': 'linkDown',
                'connection': id,
                'disconnect': {
                  'requested': false,
                  'reason': 'gone',
                  'bondRejected': true,
                },
              }),
            );
        }),
      );
      final why = await (await connect(phone)).disconnected;
      expect((why.reason, why.bondRejected), ('gone', true));
    });

    test(
      'an operation the camera does not know is answered as an error',
      () async {
        final program = await startProgram(fastConfig());
        final socket = await WebSocket.connect('${program.address}');
        addTearDown(socket.close);
        socket
          ..add('nonsense')
          ..add(jsonEncode({'id': 9, 'op': 'fly'}));
        final answer = await socket.skip(1).first;
        expect(jsonDecode(answer as String), {
          'id': 9,
          'error': {'type': 'other', 'message': contains('fly')},
        });
      },
    );
  });
}
