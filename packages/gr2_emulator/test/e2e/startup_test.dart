import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:gr2_emulator/gr2_emulator.dart';
import 'package:test/test.dart';

import 'e2e_support.dart';

void main() {
  for (final automaticStation in [true, false]) {
    for (final restartFirst in [false, true]) {
      test('menu Wi-Fi off settles startup once '
          '(auto=$automaticStation, restart=$restartFirst)', () async {
        final async = FakeAsync();
        late final Future<void> closing;
        var streamClosed = 0;
        async.run((_) {
          final emulator = Gr2Emulator(
            options: Gr2EmulatorOptions(
              automaticStation: automaticStation,
              generatedPictures: 0,
              camera: const CameraOptions(
                accessPointStartDuration: Duration(minutes: 10),
              ),
            ),
          );
          final events = <PowerEvent>[];
          emulator.camera.power.events.listen(
            events.add,
            onDone: () => streamClosed++,
          );
          var readyCount = 0;
          unawaited(emulator.start().then((_) => readyCount++));
          async.flushMicrotasks();
          expect(readyCount, 0);
          expect(emulator.camera.power.accessPointRequested, isTrue);
          if (restartFirst) {
            emulator.camera.properties.setString(
              Gr2Property.wifiSsid,
              'Pending_AP',
            );
            async.flushMicrotasks();
            expect(readyCount, 0);
          }
          emulator.camera.power.setWifiFromMenu(on: false);
          async.flushMicrotasks();
          expect(readyCount, 1);
          expect(emulator.isListening, isFalse);
          expect(emulator.camera.power.powered, isTrue);
          expect(emulator.camera.power.accessPointRequested, isFalse);
          expect(emulator.camera.power.accessPointUp, isFalse);
          expect(emulator.camera.power.webServiceRunning, isFalse);
          expect(
            events.whereType<AccessPointStopped>().single.restarting,
            isFalse,
          );

          emulator.camera.power.setWifiFromMenu(on: false);
          async.elapse(const Duration(minutes: 11));
          expect(readyCount, 1);
          expect(events.whereType<AccessPointStopped>(), hasLength(1));
          expect(events.whereType<AccessPointStarted>(), isEmpty);
          expect(events.whereType<AccessPointRestarted>(), isEmpty);
          expect(events.whereType<WebServiceStarted>(), isEmpty);
          expect(emulator.isListening, isFalse);

          closing = emulator.close();
          expect(identical(emulator.close(), closing), isTrue);
        });
        // Stream cancellation can finish in the outer zone. Drain both queues.
        var closed = false;
        final draining = Future.doWhile(() async {
          async.flushMicrotasks();
          await Future<void>.delayed(Duration.zero);
          return !closed;
        });
        try {
          await closing;
        } finally {
          closed = true;
          await draining;
        }
        expect(streamClosed, 1);
        expect(async.pendingTimers, isEmpty);
      });
    }

    test('settings restart still waits for AP readiness '
        '(automaticStation=$automaticStation)', () async {
      // Fake time holds the access point's first start until the settings
      // change has run; the listener's real socket work completes in the
      // outer zone, so each pump drains both queues.
      final async = FakeAsync();
      Future<void> pump(bool Function() done) async {
        for (var i = 0; !done() && i < 1000; i++) {
          async.flushMicrotasks();
          await Future<void>.delayed(Duration.zero);
        }
        expect(done(), isTrue);
      }

      late final Gr2Emulator emulator;
      // Closing in the fake zone; close() answers the same future each time.
      Future<void> close() async {
        late final Future<void> closing;
        async.run((_) {
          closing = emulator.close();
        });
        var closed = false;
        unawaited(closing.then((_) => closed = true));
        await pump(() => closed);
      }

      final events = <PowerEvent>[];
      var ready = false;
      async.run((_) {
        emulator = Gr2Emulator(
          options: Gr2EmulatorOptions(
            automaticStation: automaticStation,
            generatedPictures: 0,
            camera: const CameraOptions(
              accessPointStartDuration: Duration(seconds: 1),
              accessPointStopDuration: Duration.zero,
            ),
          ),
        );
        addTearDown(close);
        emulator.camera.power.events.listen(events.add);
        unawaited(emulator.start().then((_) => ready = true));
        emulator.camera.properties.setString(Gr2Property.wifiSsid, 'New_AP');
        // The settings change restarts through a zero-delay timer.
        async.elapse(Duration.zero);
      });
      expect(ready, isFalse);
      expect(emulator.isListening, isFalse);
      expect(events.whereType<AccessPointStopped>(), isEmpty);
      expect(events.whereType<AccessPointStarted>(), isEmpty);
      async.elapse(const Duration(seconds: 1));
      await pump(() => ready);
      expect(emulator.camera.power.accessPointUp, isTrue);
      expect(emulator.isListening, automaticStation);
      expect(
        events.whereType<AccessPointStarted>().single.config.ssid,
        'New_AP',
      );
      expect(events.whereType<AccessPointRestarted>(), isEmpty);
      expect(
        events.whereType<WebServiceStarted>(),
        hasLength(automaticStation ? 1 : 0),
      );
      await close();
    });

    test('settings restart at the first AP start waits for the new AP '
        '(automaticStation=$automaticStation)', () async {
      final emulator = Gr2Emulator(
        options: Gr2EmulatorOptions(
          automaticStation: automaticStation,
          generatedPictures: 0,
          camera: const CameraOptions(
            accessPointStartDuration: Duration(milliseconds: 1),
            accessPointStopDuration: Duration(milliseconds: 3),
          ),
        ),
      );
      addTearDown(emulator.close);
      final events = <PowerEvent>[];
      final subscription = emulator.camera.power.events.listen((event) {
        events.add(event);
        if (event is AccessPointStarted) {
          // Subscribed before start(), so this runs before the emulator's
          // queued operation for the same event: that operation is stale.
          scheduleMicrotask(
            () => emulator.camera.properties.setString(
              Gr2Property.wifiSsid,
              'New_AP',
            ),
          );
        }
      });
      addTearDown(subscription.cancel);
      await emulator.start().timeout(const Duration(seconds: 5));
      expect(
        events.whereType<AccessPointRestarted>().single.config.ssid,
        'New_AP',
      );
      expect(emulator.camera.power.accessPointUp, isTrue);
      expect(emulator.isListening, automaticStation);
      if (!automaticStation) {
        expect(
          emulator.camera.power.stationJoined(Gr2Emulator.automaticStationMac),
          isTrue,
        );
        await emulator.settle();
      }
      expect((await cameraJson(emulator.port, '/v1/ping'))['errCode'], 200);
    });

    // Subscribed after start(), so the emulator's operation for the first
    // AP start runs first and may signal readiness before the settings
    // restart. Each depth lands that restart at a different point of
    // start()'s remaining work; a restart before start() returns must be
    // waited for, one after it is a later change.
    test('settings restart microtasks after the first AP start is waited '
        'for (automaticStation=$automaticStation)', () async {
      var waitedFor = 0;
      for (var depth = 1; depth <= 8; depth++) {
        final emulator = Gr2Emulator(
          options: Gr2EmulatorOptions(
            automaticStation: automaticStation,
            generatedPictures: 0,
            camera: const CameraOptions(
              accessPointStartDuration: Duration(milliseconds: 1),
              accessPointStopDuration: Duration(milliseconds: 3),
            ),
          ),
        );
        addTearDown(emulator.close);
        var changed = false;
        var restarted = false;
        final starting = emulator.start().then(
          (_) => (
            changed: changed,
            restarted: restarted,
            up: emulator.camera.power.accessPointUp,
            listening: emulator.isListening,
          ),
        );
        final subscription = emulator.camera.power.events.listen((event) {
          if (event is AccessPointRestarted) restarted = true;
          if (event is! AccessPointStarted) return;
          void step(int remaining) => scheduleMicrotask(() {
            if (remaining > 1) {
              step(remaining - 1);
            } else {
              changed = true;
              emulator.camera.properties.setString(
                Gr2Property.wifiSsid,
                'New_AP',
              );
            }
          });
          step(depth);
        });
        addTearDown(subscription.cancel);
        final result = await starting.timeout(const Duration(seconds: 5));
        expect(result.up, isTrue, reason: 'depth $depth');
        expect(result.listening, automaticStation, reason: 'depth $depth');
        expect(result.restarted, result.changed, reason: 'depth $depth');
        if (result.changed) waitedFor++;
        await until(() => changed);
        await subscription.cancel();
        await emulator.close();
      }
      // At least one depth must land inside start().
      expect(waitedFor, greaterThan(0));
    });
  }

  test(
    'settings restart during the first bind waits for the new listener',
    () async {
      final emulator = Gr2Emulator(
        options: const Gr2EmulatorOptions(
          generatedPictures: 0,
          camera: CameraOptions(
            accessPointStartDuration: Duration(milliseconds: 1),
            accessPointStopDuration: Duration(milliseconds: 3),
          ),
        ),
      );
      addTearDown(emulator.close);
      final events = <PowerEvent>[];
      var listeningAtChange = true;
      final subscription = emulator.camera.power.events.listen((event) {
        events.add(event);
        if (event is WebServiceStarted &&
            events.whereType<WebServiceStarted>().length == 1) {
          // The station joins inside the AccessPointStarted operation, which
          // then binds; this runs while that bind is pending.
          scheduleMicrotask(() {
            listeningAtChange = emulator.isListening;
            emulator.camera.properties.setString(
              Gr2Property.wifiSsid,
              'New_AP',
            );
          });
        }
      });
      addTearDown(subscription.cancel);
      await emulator.start().timeout(const Duration(seconds: 5));
      expect(listeningAtChange, isFalse);
      expect(emulator.isListening, isTrue);
      expect(emulator.camera.power.accessPointUp, isTrue);
      expect(
        events.whereType<AccessPointRestarted>().single.config.ssid,
        'New_AP',
      );
      expect(events.whereType<WebServiceStarted>(), hasLength(2));
      expect((await cameraJson(emulator.port, '/v1/ping'))['errCode'], 200);
    },
  );

  for (final (action, automaticStation) in [
    (null, true),
    ('power-off', true),
    ('wifi', true),
    ('wifi', false),
  ]) {
    test(
      action == null
          ? 'SIGINT exits during pending AP startup'
          : 'control $action cancels readiness and SIGINT exits '
                '(automaticStation=$automaticStation)',
      () async {
        final directory = Directory.systemTemp.createTempSync('gr2-startup-');
        addTearDown(() => directory.deleteSync(recursive: true));
        final config = File('${directory.path}/config.json')
          ..writeAsStringSync(
            jsonEncode({
              'camera': {'accessPointStartDurationMs': 600000},
            }),
          );
        final reserved = await ServerSocket.bind(
          InternetAddress.loopbackIPv4,
          0,
        );
        final controlPort = reserved.port;
        await reserved.close();
        final process = await Process.start(Platform.resolvedExecutable, [
          'run',
          'bin/gr2_emulator.dart',
          '--port',
          '0',
          '--control-port',
          '$controlPort',
          '--pictures',
          '0',
          '--config',
          config.path,
          if (!automaticStation) '--manual-stations',
        ]);
        addTearDown(() => process.kill(ProcessSignal.sigkill));
        final errors = utf8.decodeStream(process.stderr);
        final lines = StreamIterator(
          process.stdout
              .transform(utf8.decoder)
              .transform(const LineSplitter()),
        );
        addTearDown(lines.cancel);
        var started = false;
        while (await lines.moveNext().timeout(const Duration(seconds: 15))) {
          if (lines.current == 'camera PoweredOn') {
            started = true;
            break;
          }
        }
        expect(started, isTrue);
        if (action != null) {
          final client = HttpClient();
          try {
            final request = await client.postUrl(
              Uri.parse('http://127.0.0.1:$controlPort/actions/$action'),
            );
            if (action == 'wifi') {
              request.headers.contentType = ContentType.json;
              request.write(jsonEncode({'on': false}));
            }
            final response = await request.close();
            expect(response.statusCode, 200);
            final body = jsonDecode(
              await utf8.decodeStream(response),
            ) as Map<String, dynamic>;
            expect(
              (body['state'] as Map<String, dynamic>)['listening'],
              isFalse,
            );
          } finally {
            client.close(force: true);
          }
          var settled = false;
          while (await lines.moveNext().timeout(const Duration(seconds: 5))) {
            expect(lines.current, isNot('camera AccessPointStarted'));
            expect(lines.current, isNot('camera AccessPointRestarted'));
            if (lines.current.startsWith('GR II emulator ready:')) {
              expect(lines.current, contains('listening=false'));
              settled = true;
              break;
            }
          }
          expect(settled, isTrue);
          // Readiness must settle before a signal can release start().
        }
        process.kill(ProcessSignal.sigint);
        expect(await process.exitCode.timeout(const Duration(seconds: 10)), 0);
        expect(await errors, isEmpty);
      },
    );
  }
}
