import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:gr2_emulator/src/camera/camera.dart';
import 'package:gr2_emulator/src/camera/options.dart';
import 'package:gr2_emulator/src/camera/property.dart';
import 'package:gr2_emulator/src/card_content/card_content.dart';
import 'package:gr2_emulator/src/httpd/web_app.dart';
import 'package:gr2_emulator/src/media/media_options.dart';
import 'package:gr2_emulator/src/webapi/web_api.dart';
import 'package:gr2_emulator/src/webapi/web_api_options.dart';
import 'package:test/test.dart';

const _ok = '{"errCode": 200,"errMsg": "OK"}\n';
const _bad = '{"errCode": 400,"errMsg": "Bad Request"}\n';
const _precondition = '{"errCode": 412,"errMsg": "Precondition Failed"}\n';
const _media = MediaOptions(
  fullSizeDivisor: 128,
  viewLongEdge: 32,
  thumbnailWidth: 16,
  thumbnailHeight: 12,
);

Gr2Camera _camera({DateTime Function()? clock}) => Gr2Camera(
  recorder: const GeneratedCaptureRecorder(options: _media),
  clock: clock ?? () => DateTime(2026, 11, 19, 12),
  options: const CameraOptions(
    focusDuration: Duration(milliseconds: 2),
    shutterLag: Duration(milliseconds: 1),
    exposureDuration: Duration(milliseconds: 2),
    storeDuration: Duration(milliseconds: 3),
  ),
);

Future<WebAnswer> _request(
  Gr2WebApi api,
  String path, {
  WebMethod method = WebMethod.get,
  String body = '',
  int connection = 1,
}) async => api.handle(
  WebRequest(
    connection: connection,
    method: method,
    uri: path,
    body: Uint8List.fromList(latin1.encode(body)),
  ),
);

Future<String> _text(
  Gr2WebApi api,
  String path, {
  WebMethod method = WebMethod.get,
  String body = '',
  int connection = 1,
}) async => ((await _request(
  api,
  path,
  method: method,
  body: body,
  connection: connection,
)) as WebJson).text;

/// A timed `shoot/start` with [body]: the answer comes from a load.
Future<String> _timedText(Gr2WebApi api, String body) async {
  final answer = await _request(
    api,
    '/v1/camera/shoot/start',
    method: WebMethod.post,
    body: body,
  );
  return ((await (answer as WebLoad).loaded)() as WebJson).text;
}

/// Exposure mode M with the shutter at B: `shoot/start` exposes until a
/// stop.
void _bulb(Gr2Camera camera) => camera.properties
  ..set(Gr2Property.shootingMode, ShootingMode.m)
  ..set(Gr2Property.tv, TvValue.bulb);

final class _Host implements WebHost {
  final closed = <int>[];
  @override
  void close(int connection) => closed.add(connection);
}

void main() {
  test('fixed versus built replies, mask routes and parser errors', () async {
    final camera = _camera();
    final api = Gr2WebApi(camera);
    addTearDown(() async {
      await api.close();
      await camera.dispose();
    });
    expect(
      await _text(api, '/v1/constants/lens'),
      '{\n"errCode" : 200,\n"errMsg" : "OK"\n}',
    );
    expect(
      await _text(api, '/v1/status/lens'),
      '{\n"errCode" : 200,\n"errMsg" : "OK",\n'
      '"focused" : false,\n"focusLocked" : false\n}',
    );
    expect(
      await _text(api, '/v1/ping'),
      '{\n"errCode" : 200,\n"errMsg" : "OK",\n'
      '"datetime" : "2026-11-19T12:00:00"\n}',
    );
    expect(
      await _text(api, '/v1/lens/focus/unlock', method: WebMethod.post),
      _precondition,
    );
    expect(await _text(api, '/v1/ping?info=9'), _bad);
    // \[design\] Every `info` value answers `datetime` only.
    expect(
      await _text(api, '/v1/ping?info=2'),
      '{\n"errCode" : 200,\n"errMsg" : "OK",\n'
      '"datetime" : "2026-11-19T12:00:00"\n}',
    );
    expect(
      await _request(
        api,
        '/v1/params/camera',
        method: WebMethod.options,
        body: 'av=INVALID',
      ),
      isA<WebOptions>(),
    );
    expect(
      await _request(api, '/v1/ping', method: WebMethod.put),
      isA<WebStatusPage>().having((p) => p.page, 'page', WebPage.notFound),
    );
  });

  test('camera PUT writes validated values in firmware order', () async {
    final camera = _camera();
    final api = Gr2WebApi(camera);
    final writes = <int>[];
    final subscription = camera.properties.changes.listen(
      (change) => writes.add(change.id),
    );
    addTearDown(() async {
      await subscription.cancel();
      await api.close();
      await camera.dispose();
    });
    final answer = await _text(
      api,
      '/v1/params/camera',
      method: WebMethod.put,
      body:
          'effect=efc_monochrome&meteringMode=spot&WBMode=daylight&'
          'flashxv=+4.0&xv=-4.0&sv=200&tv=1.250&av=4.0&'
          'movieSize=HD60p&stillSize=M3_43',
    );
    final ordered = [
      Gr2Property.pictSize,
      Gr2Property.pictAspect,
      Gr2Property.movieSize,
      Gr2Property.frameRate,
      Gr2Property.av,
      Gr2Property.tv,
      Gr2Property.sv,
      Gr2Property.expComp,
      Gr2Property.flashExpDelta,
      Gr2Property.wb,
      Gr2Property.expMetering,
      Gr2Property.effect,
    ].map((p) => p.id).toList();
    expect(writes.where(ordered.contains).toList(), ordered);
    // The handler writes raw slots; the getters (`FUN_a00db30e`, the
    // `PROPID_AV` getter) depend on flash and exposure mode.
    expect(camera.properties.getRaw(Gr2Property.flashExpDelta.id), 192);
    // FUN_a02b52fe: `stillSize` M3_43 is (3, 1) at 0xa0341970, written as
    // size 0x1e then aspect 0x1d (low bytes); `movieSize` HD60p is
    // (0, 0x02d00500) at 0xa0341a54, written as the size word to 0x22 and
    // the frame rate's low byte to 0x23.
    expect(camera.properties.getRaw(Gr2Property.pictSize.id), 3);
    expect(camera.properties.getRaw(Gr2Property.pictAspect.id), 1);
    expect(camera.properties.getRaw(Gr2Property.movieSize.id), 0x02d00500);
    expect(camera.properties.getRaw(Gr2Property.frameRate.id), 0);
    // gr2-http-api.md §5: the props writer reads evaluated values; `effect`
    // comes from PROPID_COLOR_MODE (0x2d), which the PUT never writes.
    expect(
      answer,
      allOf(
        contains('"stillSize" : "M3_43"'),
        contains('"movieSize" : "HD60p"'),
        contains('"effect" : "efc_monochrome"'),
      ),
    );
    expect(
      await _text(api, '/v1/props'),
      contains('"effect" : "efc_monochrome"'),
    );
    writes.clear();
    expect(
      await _text(
        api,
        '/v1/params/camera',
        method: WebMethod.put,
        body: 'av=5.6&tv=INVALID',
      ),
      _bad,
    );
    expect(writes, isEmpty);
    // gr2-http-api.md §7.1: a body with only unknown names, or an empty
    // one, answers 200 with the properties and writes nothing.
    for (final body in ['shootMode=continuous&unknown=1', '']) {
      expect(
        await _text(
          api,
          '/v1/params/camera?av=5.6',
          method: WebMethod.put,
          body: body,
        ),
        startsWith('{\n"errCode" : 200,\n"errMsg" : "OK",\n'),
        reason: body,
      );
    }
    expect(writes, isEmpty);
    expect(camera.properties.getRaw(Gr2Property.av.id), 192);
  });

  // FUN_a02b52fe (research/protocol/gr2-http-api.md §7.1) never reads the
  // exposure mode: `av` and `tv` are written in `movie` too, where avList
  // and tvList are empty.
  test('camera PUT writes av and tv in exposure mode movie', () async {
    final camera = _camera()
      ..properties.set(Gr2Property.shootingMode, ShootingMode.movie);
    final api = Gr2WebApi(camera);
    addTearDown(() async {
      await api.close();
      await camera.dispose();
    });
    final writes = <int>[];
    final subscription = camera.properties.changes.listen(
      (change) => writes.add(change.id),
    );
    addTearDown(subscription.cancel);
    expect(
      await _text(
        api,
        '/v1/params/camera',
        method: WebMethod.put,
        body: 'av=4.0&tv=1.250',
      ),
      allOf(startsWith('{\n"errCode" : 200,'), contains('"avList" : [],')),
    );
    expect(writes, containsAll([Gr2Property.av.id, Gr2Property.tv.id]));
    expect(camera.properties.getRaw(Gr2Property.av.id), 192);
  });

  // FUN_a02b52fe (research/protocol/gr2-http-api.md §7.1): col_vivid,
  // col_custom1 and col_custom2 go to PROPID_IMAGE_SETTINGS and clear
  // PROPID_EFFECT; every other effect goes the other way.
  test('camera PUT splits effect between image settings and effect', () async {
    final camera = _camera();
    final api = Gr2WebApi(camera);
    addTearDown(() async {
      await api.close();
      await camera.dispose();
    });
    Future<(int, int)> put(String effect) async {
      await _text(
        api,
        '/v1/params/camera',
        method: WebMethod.put,
        body: 'effect=$effect',
      );
      return (
        camera.properties.getRaw(Gr2Property.imageSettings.id),
        camera.properties.getRaw(Gr2Property.effect.id),
      );
    }

    expect(await put('efc_monochrome'), (0, 5));
    expect(await put('col_vivid'), (1, 0));
    // `off` takes its own branch (0xa02b53be) and writes 0 to both
    // properties (research/protocol/gr2-http-api.md §7.1).
    expect(await put('off'), (0, 0));
    expect(await put('col_custom2'), (4, 0));
    expect(await put('col_bright'), (0, 2));
    expect(await put('off'), (0, 0));
  });

  test(
    'device PUT combinations, raw values, CORS and reset lifetime',
    () async {
      final camera = _camera();
      final api = Gr2WebApi(camera);
      addTearDown(() async {
        await api.close();
        await camera.dispose();
      });
      expect(
        await _text(api, '/v1/params/device', method: WebMethod.put),
        _bad,
      );
      expect(
        await _text(
          api,
          '/v1/params/device',
          method: WebMethod.put,
          body: 'ssid=NEW',
        ),
        _bad,
      );
      expect(
        await _text(
          api,
          '/v1/params/device',
          method: WebMethod.put,
          body: 'ssid=NEW&comment=plain+text',
        ),
        _ok,
      );
      expect(camera.properties.getString(Gr2Property.wifiSsid), isNot('NEW'));
      expect(
        await _text(
          api,
          '/v1/params/device',
          method: WebMethod.put,
          body: 'ssid=NEW&key=ABCDEFGH&channel=6tail&latlng=35.1234,139.5678',
        ),
        _ok,
      );
      expect(camera.properties.getString(Gr2Property.wifiSsid), 'NEW');
      expect(camera.properties.get(Gr2Property.wifiChannel), 6);
      expect(camera.hasWebPosition, isTrue);
      expect(api.allowOrigin, 'http://www.ricoh-imaging.co.jp');
      camera.properties.setString(
        Gr2Property.webAllowOrigin,
        'http://example.com',
      );
      expect(api.allowOrigin, 'http://example.com');
      api.reset();
      expect(api.allowOrigin, 'http://example.com');
      expect(camera.hasWebPosition, isFalse);
      expect(api.state['captured'], isFalse);
    },
  );

  // research/protocol/gr2-http-api.md §7.2: GPGGA and GPRMC together give a
  // position; the parameters fill one GPS record in table order (gpgga,
  // gprmc, latlng), so a `latlng` sent with them overwrites the latitude
  // and longitude. Words from test/wire/fixtures/gps.json.
  group('device PUT position', () {
    const gpgga =
        r'gpgga=$GPGGA,123519,4807.038,N,01131.000,E,1,08,0.9,545.4,M,'
        '46.9,M,,*47';
    const gprmc =
        r'gprmc=$GPRMC,123519,A,4807.038,N,01131.000,E,022.4,084.4,230394,'
        '003.1,W,A*6A';
    for (final (name, body, latitude, longitude) in [
      ('GPGGA with GPRMC', '$gpgga&$gprmc', 0x180e10e7, 0x05be0000),
      (
        'latlng over GPGGA',
        '$gpgga&latlng=35.12345,139.12345',
        0x118ec2af,
        0x458ec364,
      ),
    ]) {
      test(name, () async {
        final camera = _camera();
        final api = Gr2WebApi(camera);
        addTearDown(() async {
          await api.close();
          await camera.dispose();
        });
        expect(
          await _text(
            api,
            '/v1/params/device',
            method: WebMethod.put,
            body: body,
          ),
          _ok,
        );
        expect(camera.hasWebPosition, isTrue);
        expect(camera.properties.get(Gr2Property.webGpsLatitude), latitude);
        expect(camera.properties.get(Gr2Property.webGpsLongitude), longitude);
      });
    }
  });

  test('change replacement; POST ping sends no echo line', () async {
    final camera = _camera();
    final api = Gr2WebApi(camera);
    final host = _Host();
    api.attach(host);
    addTearDown(() async {
      await api.close();
      await camera.dispose();
    });
    final first =
        await _request(api, '/v1/changes', connection: 10) as WebChanges;
    final firstLines = <String>[];
    final sub1 = first.messages.listen(firstLines.add);
    final second = await _request(
      api,
      '/v1/changes?heartbeat=on',
      connection: 11,
    ) as WebChanges;
    final secondLines = <String>[];
    final sub2 = second.messages.listen(secondLines.add);
    expect(host.closed, [10]);
    api.connectionClosed(10);
    expect(api.state['changesConnection'], 11);
    expect(
      await _text(
        api,
        '/v1/ping',
        method: WebMethod.post,
        body: 'echo=Hello_2',
      ),
      _ok,
    );
    expect(firstLines, isEmpty);
    expect(secondLines, isEmpty);
    await sub1.cancel();
    await sub2.cancel();
  });

  test('capture state and captured flag follow notifications', () {
    fakeAsync((async) {
      final camera = _camera(clock: async.getClock(DateTime(2026, 11, 19)).now);
      final api = Gr2WebApi(camera);
      String? answer;
      unawaited(
        _text(
          api,
          '/v1/camera/shoot',
          method: WebMethod.post,
        ).then((text) => answer = text),
      );
      async.flushMicrotasks();
      expect(
        answer,
        '{\n"errCode" : 200,\n"errMsg" : "OK",\n'
        '"focused" : false,\n"focusLocked" : false,\n"captured" : false\n}',
      );
      async.elapse(const Duration(milliseconds: 4));
      expect(camera.capture.busy, isTrue);
      async.elapse(const Duration(milliseconds: 10));
      expect(camera.capture.busy, isFalse);
      expect(api.state['captured'], isTrue);
      expect(camera.storages.database.count, 1);
      // Service stop and start leave the flag (state +0x24) alone.
      api.reset();
      expect(api.state['captured'], isTrue);
      unawaited(_text(api, '/v1/camera/shoot', method: WebMethod.post));
      async.flushMicrotasks();
      expect(api.state['captured'], isFalse);
      unawaited(api.close());
      unawaited(camera.dispose());
      async.flushMicrotasks();
    });
  });

  group('answer kinds and masks of the routes GR Photo calls', () {
    test('PUT params/camera answers mask 6', () async {
      final camera = _camera();
      final api = Gr2WebApi(camera);
      addTearDown(() async {
        await api.close();
        await camera.dispose();
      });
      final answer = await _text(
        api,
        '/v1/params/camera',
        method: WebMethod.put,
        body: 'av=4.0',
      );
      // `FUN_a02b52fe` ends with the writer at mask 6, the camera status
      // and parameter blocks: `/v1/variables/camera` uses the same mask.
      expect(answer, await _text(api, '/v1/variables/camera'));
      expect(answer, isNot(await _text(api, '/v1/params/camera')));
      expect(answer, isNot(await _text(api, '/v1/status/camera')));
    });

    test('status/device answers mask 0x20 only', () async {
      final camera = _camera();
      final api = Gr2WebApi(camera);
      addTearDown(() async {
        await api.close();
        await camera.dispose();
      });
      final status = await _text(api, '/v1/status/device');
      expect(status, startsWith('{\n"errCode" : 200,\n"errMsg" : "OK",\n'));
      expect(status, contains('"battery" : '));
      expect(status, contains('"storages" : '));
      for (final other in [
        '"model"', // 0x10
        '"ssid"', // 0x40
        '"state"', // 0x2
        '"focused"', // 0x200
        '"captured"', // 0x8000
      ]) {
        expect(status, isNot(contains(other)));
      }
    });

    // research/protocol/gr2-http-api.md §8.3: the parser reads `ms` with
    // `strtol` (`FUN_a02bca2e`, so `abc` is 0) and refuses a value outside
    // 0 to 10000 with the 400 line. A present `ms` (flag bits 1 and 2,
    // `FUN_a02b525a`) takes the timed path, 0 included.
    for (final (body, expected) in [
      ('', _ok),
      ('ms=10001', _bad),
      ('ms=-1', _bad),
    ]) {
      test(
        'shoot/start with "$body" answers ${expected == _ok ? 'OK' : '400'}',
        () {
          fakeAsync((async) {
            final camera = _camera();
            camera.properties.set(Gr2Property.contMode, ContMode.continuous);
            final api = Gr2WebApi(camera);
            String? answer;
            unawaited(
              _text(
                api,
                '/v1/camera/shoot/start',
                method: WebMethod.post,
                body: body,
              ).then((text) => answer = text),
            );
            async.flushMicrotasks();
            expect(answer, expected);
            async.elapse(const Duration(milliseconds: 100));
            expect(camera.capture.busy, expected == _ok);
            unawaited(api.close());
            unawaited(camera.dispose());
            async.elapse(const Duration(seconds: 1));
          });
        },
      );
    }

    // `FUN_a02bfa9c` posts the start, sleeps `ms`, posts the stop; then
    // `FUN_a02b525a` clears `captured` and answers mask 0x8200. A bulb
    // exposure runs until that stop.
    for (final (ms, wait) in [
      ('1000', const Duration(milliseconds: 1000)),
      ('abc', Duration.zero),
    ]) {
      test('shoot/start with ms=$ms stops the run after $wait', () {
        fakeAsync((async) {
          final camera = _camera(
            clock: async.getClock(DateTime(2026, 11, 19)).now,
          );
          _bulb(camera);
          final api = Gr2WebApi(camera);
          String? answer;
          unawaited(_timedText(api, 'ms=$ms').then((text) => answer = text));
          async.flushMicrotasks();
          if (wait > Duration.zero) {
            async.elapse(wait - const Duration(milliseconds: 1));
            expect(answer, isNull);
            expect(camera.capture.busy, isTrue);
          }
          async.elapse(const Duration(milliseconds: 1));
          expect(answer, startsWith('{\n"errCode" : 200,\n"errMsg" : "OK",\n'));
          expect(answer, endsWith('"captured" : false\n}'));
          async.elapse(const Duration(seconds: 2));
          expect(camera.capture.busy, isFalse);
          expect(camera.storages.database.count, 1);
          unawaited(api.close());
          unawaited(camera.dispose());
          async.elapse(const Duration(seconds: 1));
        });
      });
    }

    // `FUN_a02b525a` clears `captured` only after the timed wait.
    test('a timed shoot/start clears captured when it answers', () {
      fakeAsync((async) {
        final camera = _camera(
          clock: async.getClock(DateTime(2026, 11, 19)).now,
        );
        final api = Gr2WebApi(camera);
        unawaited(_text(api, '/v1/camera/shoot', method: WebMethod.post));
        async.elapse(const Duration(seconds: 2));
        expect(api.state['captured'], isTrue);
        _bulb(camera);
        String? answer;
        unawaited(_timedText(api, 'ms=1000').then((text) => answer = text));
        async.elapse(const Duration(milliseconds: 999));
        expect(api.state['captured'], isTrue);
        async.elapse(const Duration(milliseconds: 1));
        expect(answer, endsWith('"captured" : false\n}'));
        expect(api.state['captured'], isFalse);
        unawaited(api.close());
        unawaited(camera.dispose());
        async.elapse(const Duration(seconds: 1));
      });
    });

    // research/protocol/gr2-http-api.md §8.3: the client leaving during the
    // `ms` wait does not cancel the stop, and the emulator serves other
    // requests meanwhile \[design\].
    test('a timed shoot/start posts its stop after its client leaves', () {
      fakeAsync((async) {
        final camera = _camera(
          clock: async.getClock(DateTime(2026, 11, 19)).now,
        );
        _bulb(camera);
        final api = Gr2WebApi(camera);
        unawaited(
          _request(
            api,
            '/v1/camera/shoot/start',
            method: WebMethod.post,
            body: 'ms=2000',
          ),
        );
        async.elapse(const Duration(milliseconds: 500));
        api.connectionClosed(1);
        String? ping;
        unawaited(
          _text(api, '/v1/ping', connection: 2).then((text) => ping = text),
        );
        async.flushMicrotasks();
        expect(ping, contains('"errCode" : 200'));
        expect(camera.capture.busy, isTrue);
        async.elapse(const Duration(milliseconds: 3500));
        expect(camera.capture.busy, isFalse);
        expect(camera.storages.database.count, 1);
        unawaited(api.close());
        unawaited(camera.dispose());
        async.elapse(const Duration(seconds: 1));
      });
    });

    // research/protocol/gr2-http-api.md §8.1, §8.3: a timed shoot/start
    // sent while a still is captured is held, and its stop, which is not
    // held, is kept for it, so `ms` still ends the exposure \[design\].
    test('a timed shoot/start sent during a still capture still ends', () {
      fakeAsync((async) {
        final camera = Gr2Camera(
          recorder: const GeneratedCaptureRecorder(options: _media),
          clock: async.getClock(DateTime(2026, 11, 19)).now,
          options: const CameraOptions(
            focusDuration: Duration(milliseconds: 2),
            shutterLag: Duration(milliseconds: 1),
            exposureDuration: Duration(seconds: 1),
            storeDuration: Duration(milliseconds: 3),
          ),
        );
        async.elapse(const Duration(seconds: 1));
        final api = Gr2WebApi(camera);
        expect(camera.capture.shoot().accepted, isTrue);
        var waited = 0;
        while (camera.properties.get(Gr2Property.captureStatus) != 1) {
          async.elapse(const Duration(milliseconds: 10));
          expect(waited++, lessThan(1000));
        }
        _bulb(camera);
        String? answer;
        unawaited(_timedText(api, 'ms=1').then((text) => answer = text));
        async.elapse(const Duration(seconds: 10));
        expect(answer, endsWith('"captured" : false\n}'));
        expect(camera.capture.busy, isFalse);
        expect(camera.storages.database.count, 2);
        unawaited(api.close());
        unawaited(camera.dispose());
        async.elapse(const Duration(seconds: 1));
      });
    });

    // A pending timed stop must not keep the emulator process alive after
    // close \[design\].
    test('close ends a timed shoot/start at once with no stop', () {
      fakeAsync((async) {
        final camera = _camera(
          clock: async.getClock(DateTime(2026, 11, 19)).now,
        );
        _bulb(camera);
        final api = Gr2WebApi(camera);
        WebAnswer? answer;
        unawaited(
          _request(
            api,
            '/v1/camera/shoot/start',
            method: WebMethod.post,
            body: 'ms=10000',
          ).then((load) async => answer = (await (load as WebLoad).loaded)()),
        );
        async.elapse(const Duration(milliseconds: 500));
        unawaited(api.close());
        async.flushMicrotasks();
        expect(answer, isA<WebHangUp>());
        async.elapse(const Duration(seconds: 11));
        expect(camera.capture.busy, isTrue);
        unawaited(camera.dispose());
        async.elapse(const Duration(seconds: 1));
      });
    });

    // research/protocol/gr2-http-api.md §8.3: a power-off ends the
    // sleeping task, so no stop is posted after the next power-on
    // \[inferred\].
    test('a power cycle during a timed shoot/start posts no stop', () {
      fakeAsync((async) {
        final camera = _camera(
          clock: async.getClock(DateTime(2026, 11, 19)).now,
        );
        _bulb(camera);
        final api = Gr2WebApi(camera);
        unawaited(
          _request(
            api,
            '/v1/camera/shoot/start',
            method: WebMethod.post,
            body: 'ms=3000',
          ),
        );
        async.elapse(const Duration(milliseconds: 500));
        camera.power.powerOff();
        async.elapse(const Duration(milliseconds: 500));
        camera.power.powerOn();
        async.elapse(const Duration(seconds: 1));
        _bulb(camera);
        expect(camera.capture.shootStart().accepted, isTrue);
        async.elapse(const Duration(seconds: 2));
        expect(camera.capture.busy, isTrue);
        unawaited(api.close());
        unawaited(camera.dispose());
        async.elapse(const Duration(seconds: 1));
      });
    });

    test('shoot/finish answers mask 0x8200 with captured true', () {
      fakeAsync((async) {
        final camera = _camera(
          clock: async.getClock(DateTime(2026, 11, 19)).now,
        );
        camera.properties.set(Gr2Property.contMode, ContMode.continuous);
        final api = Gr2WebApi(camera);
        unawaited(_text(api, '/v1/camera/shoot/start', method: WebMethod.post));
        async.elapse(const Duration(milliseconds: 50));
        expect(camera.storages.database.count, greaterThan(0));
        expect(api.state['captured'], isTrue);
        String? answer;
        unawaited(
          _text(
            api,
            '/v1/camera/shoot/finish',
            method: WebMethod.post,
          ).then((text) => answer = text),
        );
        async.flushMicrotasks();
        // Mask 0x8200 (`FUN_a02b51b6`): the lens status the capture's own
        // focus left, then `captured`.
        expect(
          answer,
          '{\n"errCode" : 200,\n"errMsg" : "OK",\n'
          '"focused" : true,\n"focusLocked" : true,\n"captured" : true\n}',
        );
        unawaited(api.close());
        unawaited(camera.dispose());
        async.elapse(const Duration(seconds: 1));
      });
    });

    // `FUN_a02b525a` stores 0 into `captured` before its OK reply.
    test('shoot/start clears captured before answering', () {
      fakeAsync((async) {
        final camera = _camera(
          clock: async.getClock(DateTime(2026, 11, 19)).now,
        );
        camera.properties.set(Gr2Property.contMode, ContMode.continuous);
        final api = Gr2WebApi(camera);
        unawaited(_text(api, '/v1/camera/shoot/start', method: WebMethod.post));
        async.elapse(const Duration(milliseconds: 50));
        unawaited(
          _text(api, '/v1/camera/shoot/finish', method: WebMethod.post),
        );
        async.elapse(const Duration(milliseconds: 50));
        expect(api.state['captured'], isTrue);
        String? answer;
        unawaited(
          _text(
            api,
            '/v1/camera/shoot/start',
            method: WebMethod.post,
          ).then((text) => answer = text),
        );
        async.flushMicrotasks();
        expect(answer, _ok);
        expect(api.state['captured'], isFalse);
        unawaited(api.close());
        unawaited(camera.dispose());
        async.elapse(const Duration(seconds: 1));
      });
    });

    test('lens/focus/lock answers mask 0x200', () {
      fakeAsync((async) {
        final camera = _camera();
        final api = Gr2WebApi(camera);
        String? answer;
        unawaited(
          _text(
            api,
            '/v1/lens/focus/lock',
            method: WebMethod.post,
            body: 'pos=50,50',
          ).then((text) => answer = text),
        );
        async.flushMicrotasks();
        expect(
          answer,
          '{\n"errCode" : 200,\n"errMsg" : "OK",\n'
          '"focused" : false,\n"focusLocked" : false\n}',
        );
        unawaited(api.close());
        unawaited(camera.dispose());
        async.elapse(const Duration(seconds: 1));
      });
    });

    test('device/finish answers the fixed OK line', () {
      fakeAsync((async) {
        final camera = _camera();
        final api = Gr2WebApi(camera);
        String? answer;
        unawaited(
          _text(
            api,
            '/v1/device/finish',
            method: WebMethod.post,
          ).then((text) => answer = text),
        );
        async.flushMicrotasks();
        expect(answer, _ok);
        unawaited(api.close());
        unawaited(camera.dispose());
        async.elapse(const Duration(seconds: 1));
      });
    });

    // FUN_a02bfc18 (research/protocol/gr2-http-api.md §8.3): single
    // drive leaves nothing for finish to stop.
    test('shoot/finish in single drive answers 412', () {
      fakeAsync((async) {
        final camera = _camera();
        final api = Gr2WebApi(camera);
        expect(camera.capture.singleFrame, isTrue);
        String? answer;
        unawaited(
          _text(
            api,
            '/v1/camera/shoot/finish',
            method: WebMethod.post,
          ).then((text) => answer = text),
        );
        async.flushMicrotasks();
        expect(answer, _precondition);
        unawaited(api.close());
        unawaited(camera.dispose());
        async.elapse(const Duration(seconds: 1));
      });
    });

    // FUN_a02bf922 (research/protocol/gr2-http-api.md §8.4): system
    // mode 9 refuses the lock.
    test('lens/focus/lock in the movie screen answers 412', () {
      fakeAsync((async) {
        final camera = Gr2Camera(
          recorder: const GeneratedCaptureRecorder(options: _media),
          clock: () => DateTime(2026, 11, 19, 12),
          options: const CameraOptions(movieScreenIsMovieMode: true),
        )..setModeDial(ShootingMode.movie);
        expect(camera.properties.get(Gr2Property.systemMode), SystemMode.movie);
        final api = Gr2WebApi(camera);
        String? answer;
        unawaited(
          _text(
            api,
            '/v1/lens/focus/lock',
            method: WebMethod.post,
          ).then((text) => answer = text),
        );
        async.flushMicrotasks();
        expect(answer, _precondition);
        unawaited(api.close());
        unawaited(camera.dispose());
        async.elapse(const Duration(seconds: 1));
      });
    });

    // FUN_a02bfc38 (research/protocol/gr2-http-api.md §8.4).
    test('lens/focus/unlock after a completed lock answers the OK line', () {
      fakeAsync((async) {
        final camera = _camera();
        final api = Gr2WebApi(camera);
        unawaited(_text(api, '/v1/lens/focus/lock', method: WebMethod.post));
        async.elapse(const Duration(milliseconds: 100));
        expect(camera.capture.focusLocked, isTrue);
        String? answer;
        unawaited(
          _text(
            api,
            '/v1/lens/focus/unlock',
            method: WebMethod.post,
          ).then((text) => answer = text),
        );
        async.flushMicrotasks();
        expect(answer, _ok);
        async.elapse(const Duration(milliseconds: 100));
        expect(camera.capture.focusLocked, isFalse);
        unawaited(api.close());
        unawaited(camera.dispose());
        async.elapse(const Duration(seconds: 1));
      });
    });
  });

  test(
    'live view sends a generated JPEG frame and ends when the client closes',
    () {
      fakeAsync((async) {
        final camera = _camera();
        final api = Gr2WebApi(
          camera,
          options: const WebApiOptions(
            liveViewWidth: 32,
            liveViewHeight: 24,
            framePeriod: Duration(seconds: 30),
            media: _media,
          ),
        );
        final host = _Host();
        api.attach(host);
        WebLiveView? stream;
        unawaited(
          _request(
            api,
            '/v1/liveview?maxfps=0',
            connection: 4,
          ).then((value) => stream = value as WebLiveView),
        );
        async.flushMicrotasks();
        Uint8List? frame;
        unawaited(stream!.nextFrame().then((value) => frame = value));
        async.elapse(Duration.zero);
        expect(frame!.take(2), [0xff, 0xd8]);
        expect(frame!.skip(frame!.length - 2), [0xff, 0xd9]);
        var pending = true;
        unawaited(
          stream!.nextFrame().then((value) {
            expect(value, isNull);
            pending = false;
          }),
        );
        api.connectionClosed(4);
        async.flushMicrotasks();
        expect(pending, isFalse);
        expect(api.state['liveViewConnection'], isNull);
        unawaited(api.close());
        unawaited(camera.dispose());
        async.flushMicrotasks();
      });
    },
  );

  // FUN_a02b4f2e (research/protocol/gr2-http-api.md §8.6).
  test('liveview/zoom answers OK only while a live view stream is open', () {
    fakeAsync((async) {
      final camera = _camera();
      final api = Gr2WebApi(
        camera,
        options: const WebApiOptions(
          liveViewWidth: 32,
          liveViewHeight: 24,
          framePeriod: Duration(seconds: 30),
          media: _media,
        ),
      )..attach(_Host());
      String? zoom() {
        String? answer;
        unawaited(
          _text(
            api,
            '/v1/liveview/zoom',
            method: WebMethod.post,
          ).then((text) => answer = text),
        );
        async.flushMicrotasks();
        return answer;
      }

      expect(zoom(), _precondition);
      WebLiveView? stream;
      unawaited(
        _request(
          api,
          '/v1/liveview?maxfps=0',
          connection: 4,
        ).then((value) => stream = value as WebLiveView),
      );
      async.flushMicrotasks();
      expect(stream, isNotNull);
      expect(zoom(), _ok);
      api.connectionClosed(4);
      async.flushMicrotasks();
      expect(zoom(), _precondition);
      unawaited(api.close());
      unawaited(camera.dispose());
      async.flushMicrotasks();
    });
  });

  // FUN_a02b5152 (research/protocol/gr2-http-api.md §8.5) checks no
  // condition: live view streams in every screen, also in system mode 9,
  // where `shoot` and `lens/focus/lock` refuse.
  for (final (screen, makeCamera, mode)
      in <(String, Gr2Camera Function(), int)>[
        (
          'playback',
          () => _camera()..power.showPlayback(),
          SystemMode.playback,
        ),
        (
          'movie',
          () => Gr2Camera(
            recorder: const GeneratedCaptureRecorder(options: _media),
            clock: () => DateTime(2026, 11, 19, 12),
            options: const CameraOptions(movieScreenIsMovieMode: true),
          )..setModeDial(ShootingMode.movie),
          SystemMode.movie,
        ),
      ]) {
    test('live view streams frames in the $screen screen', () {
      fakeAsync((async) {
        final camera = makeCamera();
        async.flushMicrotasks();
        expect(camera.properties.get(Gr2Property.systemMode), mode);
        final api = Gr2WebApi(
          camera,
          options: const WebApiOptions(
            liveViewWidth: 32,
            liveViewHeight: 24,
            framePeriod: Duration(seconds: 30),
            media: _media,
          ),
        )..attach(_Host());
        WebAnswer? answer;
        unawaited(
          _request(
            api,
            '/v1/liveview?maxfps=0',
            connection: 4,
          ).then((value) => answer = value),
        );
        async.flushMicrotasks();
        expect(answer, isA<WebLiveView>());
        Uint8List? frame;
        unawaited(
          (answer! as WebLiveView).nextFrame().then((value) => frame = value),
        );
        async.elapse(Duration.zero);
        expect(frame!.take(2), [0xff, 0xd8]);
        api.connectionClosed(4);
        unawaited(api.close());
        unawaited(camera.dispose());
        async.flushMicrotasks();
      });
    });
  }

  test('live view frames print the camera exposure', () {
    // Cameras in one exposure mode that differ in one exposure setting:
    // their first frames (all frame 0) differ only in the exposure lines.
    // Compensation applies outside M; aperture, shutter speed and ISO in M.
    fakeAsync((async) {
      Uint8List firstFrame(Map<Gr2Property, int> settings) {
        final camera = _camera();
        settings.forEach(camera.properties.set);
        final api = Gr2WebApi(
          camera,
          options: const WebApiOptions(
            liveViewWidth: 160,
            liveViewHeight: 120,
            framePeriod: Duration(seconds: 30),
            media: _media,
          ),
        )..attach(_Host());
        WebLiveView? stream;
        unawaited(
          _request(
            api,
            '/v1/liveview?maxfps=0',
            connection: 4,
          ).then((value) => stream = value as WebLiveView),
        );
        async.flushMicrotasks();
        Uint8List? frame;
        unawaited(stream!.nextFrame().then((value) => frame = value));
        async.elapse(Duration.zero);
        unawaited(api.close());
        unawaited(camera.dispose());
        async.flushMicrotasks();
        return frame!;
      }

      for (final (mode, property, value) in [
        (ShootingMode.m, Gr2Property.av, 0xb0),
        (ShootingMode.m, Gr2Property.tv, 2500),
        (ShootingMode.m, Gr2Property.sv, 480),
        (ShootingMode.p, Gr2Property.expComp, 32),
      ]) {
        final plain = firstFrame({Gr2Property.shootingMode: mode});
        expect(
          firstFrame({Gr2Property.shootingMode: mode}),
          orderedEquals(plain),
        );
        expect(
          firstFrame({Gr2Property.shootingMode: mode, property: value}),
          isNot(orderedEquals(plain)),
          reason: '$property',
        );
      }
    });
  });

  test("props applies the writer's byte and length limits", () async {
    final camera = _camera();
    final api = Gr2WebApi(camera);
    addTearDown(() async {
      await api.close();
      await camera.dispose();
    });
    final ssid = 'S' * 35;
    final key = 'K' * 67;
    camera.properties
      ..set(Gr2Property.media, 0x102)
      ..setString(Gr2Property.wifiSsid, ssid)
      ..setString(Gr2Property.wifiPassword, key);
    // Not parsed as JSON: a key of 63 bytes or more loses its closing quote
    // to the writer fault of research/protocol/gr2-http-api.md §3.5, which
    // also hides the cut to 64 bytes.
    final props = await _text(api, '/v1/props');
    expect(props, contains('"name" : "sd1",\n"equipped" : true,'));
    expect(props, contains('"ssid" : "${ssid.substring(0, 32)}",'));
    expect(props, contains('"key" : "${key.substring(0, 63)},'));
  });

  // research/protocol/gr2-http-api.md §5.1: `firmwareVersion` is the top
  // 16 bits of PROPID_APP_VERSION in upper-case hex.
  test('props prints the firmware version in upper-case hex', () async {
    final camera = _camera();
    final api = Gr2WebApi(camera);
    addTearDown(() async {
      await api.close();
      await camera.dispose();
    });
    camera.properties.set(Gr2Property.appVersion, 0x0a1b0000);
    expect(
      await _text(api, '/v1/props'),
      contains('"firmwareVersion" : "0A.1B",'),
    );
  });

  // FUN_a02be246 (research/protocol/gr2-http-api.md §5.1): the device
  // constants come from PROPID_APP_VERSION, PROPID_WIFI_MAC_ADDRESS and
  // PROPID_SERIAL_NUMBER.
  test('props shows the camera identity', () async {
    final camera = Gr2Camera(
      recorder: const GeneratedCaptureRecorder(options: _media),
      clock: () => DateTime(2026, 11, 19, 12),
      macAddress: const [0x00, 0x00, 0x5e, 0x00, 0x53, 0x2a],
    );
    final api = Gr2WebApi(camera);
    addTearDown(() async {
      await api.close();
      await camera.dispose();
    });
    expect(
      await _text(api, '/v1/props'),
      contains(
        '"model" : "GR II",\n"firmwareVersion" : "03.00",\n'
        '"macAddress" : "00:00:5e:00:53:2a",\n"serialNo" : "01234567",\n',
      ),
    );
  });

  // FUN_a02b542e (research/protocol/gr2-http-api.md §7.2, §12 item 10):
  // the clock is set at once; an impossible day rolls over \[design\].
  test('device PUT datetime sets the camera clock', () async {
    final camera = _camera();
    final api = Gr2WebApi(camera);
    addTearDown(() async {
      await api.close();
      await camera.dispose();
    });
    String ping(String datetime) =>
        '{\n"errCode" : 200,\n"errMsg" : "OK",\n"datetime" : "$datetime"\n}';
    expect(
      await _text(
        api,
        '/v1/params/device',
        method: WebMethod.put,
        body: 'datetime=2030-01-02T03:04:05',
      ),
      _ok,
    );
    expect(await _text(api, '/v1/ping'), ping('2030-01-02T03:04:05'));
    expect(
      await _text(
        api,
        '/v1/params/device',
        method: WebMethod.put,
        body: 'datetime=2027-02-31T23:59:58',
      ),
      _ok,
    );
    expect(await _text(api, '/v1/ping'), ping('2027-03-03T23:59:58'));
    expect(
      await _text(api, '/v1/props'),
      contains('"datetime" : "2027-03-03T23:59:58"'),
    );
  });

  // GR Photo takes a picture's time from `/info` `datetime`
  // (research/protocol/gr2-http-api.md §7.2): a picture taken after the
  // clock is set carries the camera clock, not the host's.
  test('a picture taken after a device PUT datetime has that time', () {
    fakeAsync((async) {
      final camera = _camera(clock: async.getClock(DateTime(2026, 11, 19)).now);
      final api = Gr2WebApi(camera);
      unawaited(
        _text(
          api,
          '/v1/params/device',
          method: WebMethod.put,
          body: 'datetime=2030-01-02T03:04:05',
        ),
      );
      unawaited(_text(api, '/v1/camera/shoot', method: WebMethod.post));
      async.elapse(const Duration(milliseconds: 20));
      expect(camera.storages.database.count, 1);
      String? info;
      unawaited(
        Future.syncValue(
          api.handle(
            WebRequest(
              connection: 2,
              method: WebMethod.get,
              uri: '/v1/photos/latest/info',
              body: Uint8List(0),
            ),
          ),
        ).then((answer) async {
          final settled = answer is WebLoad ? (await answer.loaded)() : answer;
          info = (settled as WebJson).text;
        }),
      );
      async.elapse(const Duration(seconds: 1));
      expect(info, contains('"datetime" : "2030-01-02T03:04:05"'));
      unawaited(api.close());
      unawaited(camera.dispose());
      async.flushMicrotasks();
    });
  });
}
