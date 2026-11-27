import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:gr2_emulator/src/camera/camera.dart';
import 'package:gr2_emulator/src/camera/property.dart';
import 'package:gr2_emulator/src/card_content/card_content.dart';
import 'package:gr2_emulator/src/httpd/web_app.dart';
import 'package:gr2_emulator/src/media/media_options.dart';
import 'package:gr2_emulator/src/webapi/web_api.dart';
import 'package:gr2_emulator/src/webapi/web_api_options.dart';
import 'package:test/test.dart';

Gr2Camera _camera() => Gr2Camera(recorder: const GeneratedCaptureRecorder());

Future<WebAnswer> _request(
  Gr2WebApi api,
  String uri, {
  int connection = 1,
  String body = '',
  WebMethod method = WebMethod.get,
}) async => api.handle(
  WebRequest(
    connection: connection,
    method: method,
    uri: uri,
    body: Uint8List.fromList(latin1.encode(body)),
  ),
);

final class _Host implements WebHost {
  final closed = <int>[];
  @override
  void close(int connection) => closed.add(connection);
}

void main() {
  test('live replacement closes old client; frame limits and empty ISP', () {
    fakeAsync((async) {
      final camera = _camera();
      final api = Gr2WebApi(
        camera,
        options: const WebApiOptions(
          liveViewWidth: 16,
          liveViewHeight: 16,
          liveViewFrameLimit: 1,
          framePeriod: Duration.zero,
          media: MediaOptions(quality: 50),
        ),
      );
      final host = _Host();
      api.attach(host);
      WebLiveView? first;
      WebLiveView? second;
      unawaited(
        _request(
          api,
          '/v1/liveview',
          connection: 10,
        ).then((value) => first = value as WebLiveView),
      );
      async.flushMicrotasks();
      // \[design\] `/v1/display` serves the same stream as `/v1/liveview`.
      unawaited(
        _request(
          api,
          '/v1/display',
          connection: 11,
        ).then((value) => second = value as WebLiveView),
      );
      async.flushMicrotasks();
      expect(host.closed, [10]);
      api.connectionClosed(10);
      expect(api.state['liveViewConnection'], 11);
      var oldEnded = false;
      unawaited(first!.nextFrame().then((value) => oldEnded = value == null));
      Uint8List? bytes;
      unawaited(second!.nextFrame().then((value) => bytes = value));
      async.elapse(Duration.zero);
      expect(oldEnded, isTrue);
      expect(bytes, isNotEmpty);
      var limited = false;
      unawaited(second!.nextFrame().then((value) => limited = value == null));
      async.flushMicrotasks();
      expect(limited, isTrue);
      unawaited(api.close());
      final empty = Gr2WebApi(
        camera,
        options: const WebApiOptions(liveViewFrames: false),
      );
      var noFrame = false;
      unawaited(
        _request(empty, '/v1/liveview').then((answer) async {
          noFrame = await (answer as WebLiveView).nextFrame() == null;
        }),
      );
      async.flushMicrotasks();
      expect(noFrame, isTrue);
      unawaited(empty.close());
      unawaited(camera.dispose());
      async.flushMicrotasks();
    });
  });

  test('frames come every max(framePeriod, 1000 / maxfps)', () {
    fakeAsync((async) {
      final camera = _camera();
      final api = Gr2WebApi(
        camera,
        options: const WebApiOptions(
          liveViewWidth: 16,
          liveViewHeight: 16,
          framePeriod: Duration(milliseconds: 10),
          media: MediaOptions(quality: 50),
        ),
      )..attach(_Host());
      for (final (maxfps, period) in [(5, 200), (0, 10), (240, 10)]) {
        WebLiveView? live;
        unawaited(
          _request(
            api,
            '/v1/liveview?maxfps=$maxfps',
            connection: maxfps + 100,
          ).then((value) => live = value as WebLiveView),
        );
        async.flushMicrotasks();
        Uint8List? frame;
        unawaited(live!.nextFrame().then((value) => frame = value));
        async.flushMicrotasks();
        expect(frame, isNotNull, reason: 'the first frame is immediate');
        frame = null;
        unawaited(live!.nextFrame().then((value) => frame = value));
        async.elapse(Duration(milliseconds: period - 1));
        expect(frame, isNull, reason: 'maxfps=$maxfps');
        async.elapse(const Duration(milliseconds: 1));
        expect(frame, isNotNull, reason: 'maxfps=$maxfps');
      }
      unawaited(api.close());
      unawaited(camera.dispose());
      async.flushMicrotasks();
    });
  });

  test('changes sends no heartbeat line and drops disconnected events', () {
    fakeAsync((async) {
      final camera = _camera();
      final api = Gr2WebApi(camera);
      camera.poller.settle();
      StreamSubscription<String>? subscription;
      final lines = <String>[];
      unawaited(
        _request(api, '/v1/changes?heartbeat=on').then((answer) {
          subscription = (answer as WebChanges).messages.listen(lines.add);
        }),
      );
      async.elapse(const Duration(seconds: 2));
      expect(lines, isEmpty);
      camera.properties.set(Gr2Property.wb, 2);
      async.elapse(const Duration(seconds: 2));
      expect(
        lines.single,
        '{"errCode": 200,"errMsg": "OK","changed": "camera", '
        '"focused": false, "focusLocked": false}\n',
      );
      api.connectionClosed(1);
      camera.properties.set(Gr2Property.wb, 3);
      async.elapse(const Duration(seconds: 2));
      expect(lines, hasLength(1));
      WebAnswer? bad;
      unawaited(
        _request(
          api,
          '/v1/changes?heartbeat=yes',
          connection: 2,
        ).then((answer) => bad = answer),
      );
      async.flushMicrotasks();
      expect(
        (bad! as WebJson).text,
        '{"errCode": 400,"errMsg": "Bad Request"}\n',
      );
      unawaited(subscription!.cancel());
      unawaited(api.close());
      unawaited(camera.dispose());
      async.flushMicrotasks();
    });
  });

  // FUN_a02b56ce (camera 7/8/9/10), FUN_a02b5724 (battery 1) and
  // FUN_a02b5738 (orientation property 2, 3, 4 → codes 4, 5, 6, else 3);
  // research/protocol/gr2-http-api.md §10.
  test('changes maps camera, orientation and battery events to lines', () {
    fakeAsync((async) {
      final camera = _camera();
      final api = Gr2WebApi(camera);
      camera.poller.settle();
      final lines = <String>[];
      StreamSubscription<String>? subscription;
      unawaited(
        _request(api, '/v1/changes').then((answer) {
          subscription = (answer as WebChanges).messages.listen(lines.add);
        }),
      );
      async.flushMicrotasks();
      const head = '{"errCode": 200,"errMsg": "OK"';
      String cameraLine({required bool focused, required bool locked}) =>
          '$head,"changed": "camera", "focused": $focused, '
          '"focusLocked": $locked}\n';

      // Code 8 needs focused without a lock; the two definitions rule it out.
      camera.properties
        ..set(Gr2Property.afResult, 0)
        ..set(Gr2Property.threeAStatus, 1);
      async.flushMicrotasks();
      expect(lines, [cameraLine(focused: true, locked: true)]);
      lines.clear();
      camera.properties
        ..set(Gr2Property.afResult, 1)
        ..set(Gr2Property.threeAStatus, 0);
      async.flushMicrotasks();
      expect(lines, [cameraLine(focused: false, locked: false)]);
      lines.clear();
      camera.properties.set(Gr2Property.threeAStatus, 1);
      async.flushMicrotasks();
      expect(lines, [cameraLine(focused: false, locked: true)]);
      lines.clear();

      for (final (value, ori) in const [
        (Orientation.rotated6, 6),
        (Orientation.rotated3, 3),
        (Orientation.rotated8, 8),
        (Orientation.level, 1),
      ]) {
        camera.properties.set(Gr2Property.orientation, value);
        async.elapse(const Duration(seconds: 2));
        expect(lines, ['$head,"changed": "orientation","ori": $ori}\n']);
        lines.clear();
      }

      camera.properties.set(Gr2Property.batteryLevel, 1);
      async.elapse(const Duration(seconds: 2));
      expect(lines, ['$head,"changed": "battery"}\n']);
      unawaited(subscription!.cancel());
      unawaited(api.close());
      unawaited(camera.dispose());
      async.flushMicrotasks();
    });
  });

  for (final answerFirst in [true, false]) {
    test('finish answer-before-power-off policy $answerFirst', () {
      fakeAsync((async) {
        final camera = _camera();
        final api = Gr2WebApi(
          camera,
          options: WebApiOptions(finishAnswerBeforePowerOff: answerFirst),
        );
        final host = _Host();
        api.attach(host);
        WebAnswer? answer;
        unawaited(
          _request(
            api,
            '/v1/device/finish',
            method: WebMethod.post,
          ).then((value) => answer = value),
        );
        async.elapse(Duration.zero);
        expect(answer, answerFirst ? isA<WebJson>() : isA<WebHangUp>());
        expect(host.closed, answerFirst ? isEmpty : [1]);
        expect(camera.systemMode, SystemMode.powerOff);
        unawaited(api.close());
        unawaited(camera.dispose());
        async.flushMicrotasks();
      });
    });
  }

  test('every /_gr row gets the fixed 400 line', () async {
    final camera = _camera();
    final api = Gr2WebApi(camera);
    addTearDown(() async {
      await api.close();
      await camera.dispose();
    });
    for (final (method, uri, body) in [
      (WebMethod.post, '/_gr', 'pget=WB'),
      (WebMethod.post, '/_gr', 'cmd=mode refresh'),
      (WebMethod.post, '/_gr', ''),
      (WebMethod.post, '/_gr/shell', 'cmd=ls'),
      (WebMethod.get, '/_gr/p', ''),
      (WebMethod.get, '/_GR/P?x=1', ''),
      (WebMethod.get, '/_gr/objs', ''),
      (WebMethod.get, '/_gr/objs?limit=0', ''),
    ]) {
      final answer = await _request(api, uri, method: method, body: body);
      expect(
        latin1.encode((answer as WebJson).text),
        latin1.encode('{"errCode": 400,"errMsg": "Bad Request"}\n'),
        reason: '$uri $body',
      );
    }
  });

  test('service stop/start keeps captured; power-on clears it', () {
    fakeAsync((async) {
      final camera = _camera();
      final api = Gr2WebApi(
        camera,
        options: const WebApiOptions(
          liveViewWidth: 16,
          liveViewHeight: 16,
          framePeriod: Duration(milliseconds: 10),
          media: MediaOptions(quality: 50),
        ),
      )..attach(_Host());
      // A fresh service holds the firmware's initial data at 0xa0389c50.
      expect(api.state, containsPair('captured', false));
      unawaited(_request(api, '/v1/camera/shoot', method: WebMethod.post));
      // Far past the default CameraOptions focus, shutter lag, exposure
      // and store times, which add up to 1.35 s.
      async.elapse(const Duration(seconds: 30));
      expect(api.state['captured'], isTrue);
      unawaited(_request(api, '/v1/changes', connection: 11));
      WebLiveView? live;
      unawaited(
        _request(
          api,
          '/v1/liveview?maxfps=5',
          connection: 12,
        ).then((value) => live = value as WebLiveView),
      );
      async.flushMicrotasks();
      for (var frame = 0; frame < 2; frame++) {
        unawaited(live!.nextFrame());
        async.elapse(const Duration(milliseconds: 200));
      }
      expect(api.state['frame'], 2);

      api.reset();
      expect(api.state, containsPair('liveViewConnection', null));
      expect(api.state, containsPair('changesConnection', null));
      expect(api.state, containsPair('captured', true));
      expect(api.state, containsPair('frame', 2));
      String? status;
      unawaited(
        _request(
          api,
          '/v1/status',
        ).then((answer) => status = (answer as WebJson).text),
      );
      async.flushMicrotasks();
      expect(status, contains('"captured" : true'));

      // A power-on is a boot: the RAM state comes from the image again.
      camera.power
        ..powerOff()
        ..powerOn();
      expect(api.state, containsPair('captured', false));
      expect(api.state, containsPair('frame', 0));
      unawaited(api.close());
      unawaited(camera.dispose());
      async.flushMicrotasks();
    });
  });
}
