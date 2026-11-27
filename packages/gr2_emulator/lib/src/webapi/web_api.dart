import 'dart:async';
import 'dart:convert';

import 'package:gr2_emulator/src/camera/camera.dart';
import 'package:gr2_emulator/src/camera/capture.dart';
import 'package:gr2_emulator/src/camera/change.dart';
import 'package:gr2_emulator/src/camera/power.dart';
import 'package:gr2_emulator/src/camera/property.dart';
import 'package:gr2_emulator/src/httpd/web_app.dart';
import 'package:gr2_emulator/src/webapi/live_view.dart';
import 'package:gr2_emulator/src/webapi/photos.dart';
import 'package:gr2_emulator/src/webapi/web_api_options.dart';
import 'package:gr2_emulator/src/wire/c_text.dart';
import 'package:gr2_emulator/src/wire/gps_parameters.dart';
import 'package:gr2_emulator/src/wire/parameters.dart';
import 'package:gr2_emulator/src/wire/replies.dart';
import 'package:gr2_emulator/src/wire/routes.dart';
import 'package:gr2_emulator/src/wire/tables.dart';

/// The web API (`FUN_a02b556a`, state at `0xa0389c50`): the `/v1` route
/// handlers and the HTTP service state between the daemon (`Gr2Httpd`),
/// which owns sockets, and the camera, which owns focus, recording and
/// power. Change notifications go to the changes client as the camera
/// posts them \[design\]; the firmware's serialization of them on the web
/// API task is not modelled (research/protocol/gr2-http-api.md §10).
final class Gr2WebApi implements WebApp {
  /// Connects the actual camera and media loader to the raw daemon.
  new(this.camera, {this.options = const WebApiOptions()}) {
    _photos = WebPhotos(camera, wire: options.wire);
    _events = camera.changes.listen(_changed);
    _power = camera.power.events.listen((event) {
      if (event is PoweredOn) _boot();
    });
  }

  /// The camera, never disposed by this service.
  final Gr2Camera camera;

  /// Named policies for uncertain sensor and transport behavior.
  final WebApiOptions options;

  final _liveSessions = <int, WebLiveViewSession>{};
  final _changeStreams = <int, StreamController<String>>{};

  late final StreamSubscription<ChangeEvent> _events;
  late final StreamSubscription<PowerEvent> _power;
  late final WebPhotos _photos;
  WebHost? _host;
  int? _liveConnection;
  int? _changesConnection;
  var _captured = false;
  var _frame = 0;
  var _generation = 0;
  var _boots = 0;
  final _timedStops = <Timer, Completer<WebAnswer Function()>>{};

  var _closed = false;

  /// Control-server diagnostics. Transfer counters as `FUN_a02b57ee` and
  /// `FUN_a02b5790` keep them (research/protocol/gr2-http-api.md §6.4).
  Map<String, Object?> get state => {
    'listConnection': _photos.listConnection,
    'lists': _photos.listConnection == null ? 0 : 1,
    'images': _photos.images,
    'info': _photos.info,
    'liveViewConnection': _liveConnection,
    'changesConnection': _changesConnection,
    'captured': _captured,
    'frame': _frame,
  };

  @override
  String get allowOrigin =>
      camera.properties.getString(Gr2Property.webAllowOrigin);

  @override
  void attach(WebHost host) => _host = host;

  @override
  WebAnswer handle(WebRequest request) {
    if (_closed) return const WebHangUp();
    final route = matchRoute(request.method.token, request.uri);
    if (route == null) return const WebStatusPage(WebPage.notFound);
    // \[design\] The `/_gr` console is not emulated. Its routes stay in
    // the table and every request to them, `/_gr/objs` included, gets the
    // answer the firmware gives a `/_gr` request refused for its
    // parameters: the fixed 400 line (`FUN_a02bc90c`;
    // research/protocol/gr2-console.md §1.2, gr2-http-api.md §3.2).
    if (route.path.startsWith('/_gr')) return WebJson(fixedReply(400));
    final WireParameters parameters;
    try {
      parameters = parseParameters(
        route,
        request.uri,
        body: latin1.decode(request.body),
      );
    } on FormatException {
      // The router's parser-failure branch never reaches the group handler.
      return WebJson(fixedReply(400));
    }
    return _dispatch(request, route, parameters);
  }

  WebAnswer _dispatch(
    WebRequest request,
    WireRoute route,
    WireParameters parameters,
  ) {
    switch (route.group) {
      case 1 || 2 || 3:
        return switch (_photos.handle(request, route, parameters)) {
          WebPhotoAnswer(:final answer) => answer,
          final WebPhotoLoad load => WebLoad(_loaded(load)),
        };
      case 0:
        return WebJson(pingReply(_snapshot()));
      case 4:
        return WebJson(propsReply(route.mask, _snapshot()));
      case 5:
        return _liveView(request.connection, parameters);
      case 6:
        return _changes(request.connection);
      case 7:
        _putCamera(parameters);
        return WebJson(propsReply(6, _snapshot()));
      case 9:
        _putDevice(parameters);
        return WebJson(fixedReply(200));
      case 10:
        return const WebOptions();
      case 11:
        final start = route.path.endsWith('/start');
        final pos = parameters.present.contains('pos')
            ? parameters.integer('pos')
            : null;
        final afOn = parameters.integer('af') != 0;
        final result = start
            ? camera.capture.shootStart(afOn: afOn, pos: pos)
            : camera.capture.shoot(afOn: afOn, pos: pos);
        if (!result.accepted) return WebJson(fixedReply(412));
        if (start && parameters.present.contains('ms')) {
          return WebLoad(
            _timedStop(Duration(milliseconds: parameters.integer('ms'))),
          );
        }
        _captured = false;
        if (start) return WebJson(fixedReply(200));
        return WebJson(propsReply(0x8200, _snapshot()));
      case 12:
        final result = camera.capture.shootFinish();
        if (!result.accepted) return WebJson(fixedReply(412));
        return WebJson(propsReply(0x8200, _snapshot()));
      case 15:
        final result = camera.capture.focusLock(
          pos: parameters.present.contains('pos')
              ? parameters.integer('pos')
              : null,
        );
        if (!result.accepted) return WebJson(fixedReply(412));
        return WebJson(propsReply(0x200, _snapshot()));
      case 16:
        final result = camera.capture.focusUnlock();
        if (!result.accepted) return WebJson(fixedReply(412));
        return WebJson(fixedReply(200));
      case 17:
        final result = camera.capture.zoom(
          liveViewOpen: _liveConnection != null,
        );
        if (!result.accepted) return WebJson(fixedReply(412));
        return WebJson(fixedReply(200));
      case 19:
        camera.power.finishFromWeb();
        if (!options.finishAnswerBeforePowerOff) {
          _host?.close(request.connection);
          return const WebHangUp();
        }
        return WebJson(fixedReply(200));
      case 21:
        // \[design\] `POST /v1/ping` sends no echo line to the changes
        // client (research/protocol/gr2-http-api.md §11.2).
        return WebJson(fixedReply(200));
      case 23:
        return WebJson(apisReply());
      default:
        throw StateError('Unintegrated route group ${route.group}');
    }
  }

  /// The loader of [load], run once the handler has returned, and the
  /// delivery of its result (`FUN_a02b7d78`, `FUN_a02b57ee`). A load still
  /// pending when the service stops closes its connection with nothing
  /// sent \[design\].
  Future<WebAnswer Function()> _loaded(WebPhotoLoad load) {
    final generation = _generation;
    bool gone() => generation != _generation;
    return Future<WebAnswer Function()>(() {
      if (gone()) return () => const WebHangUp();
      final deliver = load.load();
      return () => gone() ? const WebHangUp() : deliver();
    });
  }

  void _putCamera(WireParameters parameters) {
    final p = camera.properties;
    final supplied = parameters.present;
    p.locked(() {
      if (supplied.contains('stillSize')) {
        final size = parameters.values['stillSize']! as NamedPair;
        p
          ..set(Gr2Property.pictSize, size.first & 0xff)
          ..set(Gr2Property.pictAspect, size.second & 0xff);
      }
      if (supplied.contains('movieSize')) {
        final size = parameters.values['movieSize']! as NamedPair;
        p
          ..set(Gr2Property.movieSize, size.second)
          ..set(Gr2Property.frameRate, size.first & 0xff);
      }
      for (final (name, property) in const [
        ('av', Gr2Property.av),
        ('tv', Gr2Property.tv),
        ('sv', Gr2Property.sv),
        ('xv', Gr2Property.expComp),
        ('flashxv', Gr2Property.flashExpDelta),
        ('WBMode', Gr2Property.wb),
        ('meteringMode', Gr2Property.expMetering),
      ]) {
        if (supplied.contains(name)) p.set(property, parameters.integer(name));
      }
      if (supplied.contains('effect')) {
        final write = effectWrite(parameters.integer('effect'));
        p
          ..set(Gr2Property.imageSettings, write.imageSettings)
          ..set(Gr2Property.effect, write.effect);
      }
    });
  }

  void _putDevice(WireParameters parameters) {
    final p = camera.properties;
    if (parameters.present.contains('datetime')) {
      // The firmware writes the parsed fields to the RTC as they are
      // (`FUN_a00341ee` checks no day against the month, `FUN_a005ad3e`
      // stores day - 1 in its 5-bit field); what the RTC reads back
      // after an impossible date such as 02-31 is \[unknown\]. The
      // emulator rolls it over into the next month \[design\]
      // (research/protocol/gr2-http-api.md §12). Read as UTC so that the
      // host's time zone never shifts the fields.
      camera.clock.set(DateTime.parse('${parameters.string('datetime')}Z'));
    }
    p.locked(() {
      if (parameters.flags & 1 != 0) {
        camera.setAccessPoint(
          ssid: parameters.string('ssid'),
          passphrase: parameters.string('key'),
          channel: parameters.integer('channel'),
        );
      }
      if (parameters.flags & 2 != 0) {
        final gps = parameters.values['gps']! as WireGps;
        // Only the position bit: the firmware also sets altitude and
        // speed presence bits, which no `/v1` answer shows \[design\]
        // (research/protocol/gr2-http-api.md §7.2).
        p
          ..set(Gr2Property.webGps, WebGps.position)
          ..set(Gr2Property.webGpsLatitude, gps.latitude)
          ..set(Gr2Property.webGpsLongitude, gps.longitude);
      }
    });
  }

  WireSnapshot _snapshot() {
    final p = camera.properties;
    final now = camera.clock.now;
    // The props writer copies at most 32 bytes of the SSID and 64 of the
    // passphrase (research/protocol/gr2-http-api.md §5).
    String prefix(String text, int bytes) =>
        text.length <= bytes ? text : text.substring(0, bytes);
    return WireSnapshot(
      properties: {
        for (final property in Gr2Property.values) property.id: p.get(property),
      },
      model: 'GR II',
      firmwareVersion: p.get(Gr2Property.appVersion),
      macAddress: p.getBytes(Gr2Property.wifiMacAddress).take(6).toList(),
      serialNumber: p.get(Gr2Property.serialNumber),
      ssid: prefix(p.getString(Gr2Property.wifiSsid), 32),
      key: prefix(p.getString(Gr2Property.wifiPassword), 64),
      channel: p.get(Gr2Property.wifiChannel),
      datetime: cDateTimeText(
        now.year,
        now.month,
        now.day,
        now.hour,
        now.minute,
        now.second,
      ),
      captured: _captured,
    );
  }

  WebLiveView _liveView(int connection, WireParameters parameters) {
    final previous = _liveConnection;
    if (previous != null) {
      _liveSessions[previous]!.close();
      _host?.close(previous);
    }
    _liveConnection = connection;
    // The firmware stores `maxfps` in its state on every request
    // (`FUN_a02b5152`); only the frame spacing reads it here.
    // \[design\] `/v1/display` serves the same stream as `/v1/liveview`;
    // its monitor display bit is not modelled
    // (research/protocol/gr2-http-api.md §8.5).
    final session = WebLiveViewSession(
      camera: camera,
      options: options,
      nextFrameNumber: () => _frame++,
      maxfps: parameters.integer('maxfps'),
    );
    _liveSessions[connection] = session;
    return WebLiveView(session.nextFrame);
  }

  /// `heartbeat` is parsed (a bad value answers 400) but no heartbeat line
  /// is sent \[design\] (research/protocol/gr2-http-api.md §10).
  WebChanges _changes(int connection) {
    final previous = _changesConnection;
    if (previous != null) _host?.close(previous);
    _changesConnection = connection;
    final stream = StreamController<String>.broadcast(sync: true);
    _changeStreams[connection] = stream;
    return WebChanges(stream.stream);
  }

  /// A `storage` message sets `captured` before it looks for a changes
  /// client (`FUN_a02b570c`; research/protocol/gr2-http-api.md §5.5).
  void _changed(ChangeEvent event) {
    if (_closed) return;
    if (event is StorageChange) _captured = true;
    switch (event) {
      case StorageChange():
        _send(changeLine(0));
      case CameraChange():
        _send(
          changeLine(
            camera.capture.focused
                ? (camera.capture.focusLocked ? 7 : 8)
                : (camera.capture.focusLocked ? 9 : 10),
          ),
        );
      case OrientationChange():
        _send(
          changeLine(switch (event.ori) {
            1 => 3,
            6 => 4,
            3 => 5,
            8 => 6,
            _ => throw StateError('Invalid EXIF orientation ${event.ori}'),
          }),
        );
      case BatteryChange():
        _send(changeLine(1));
    }
  }

  void _send(String text) {
    _changeStreams[_changesConnection]?.add(text);
  }

  @override
  void connectionClosed(int connection) {
    // FUN_a02b5790 compares the record with the live view, list and
    // changes handles only: a live view or changes record a newer one
    // replaced matches none and falls through to the transfer release
    // (research/protocol/gr2-http-api.md §6.4).
    final replaced =
        (_liveSessions.containsKey(connection) &&
            connection != _liveConnection) ||
        (_changeStreams.containsKey(connection) &&
            connection != _changesConnection);
    _photos.connectionClosed(connection, released: replaced);
    _liveSessions.remove(connection)?.close();
    final changes = _changeStreams.remove(connection);
    if (changes != null) unawaited(changes.close());
    if (_liveConnection == connection) _liveConnection = null;
    if (_changesConnection == connection) _changesConnection = null;
  }

  /// Starts or stops the web service (`FUN_a02b55f0`, `FUN_a02b563e`);
  /// safe after daemon shutdown. Frees the loader slots (`FUN_a02bd9f8`;
  /// the firmware start keeps them \[design\]) and the list buffer, clears
  /// the list, live view and change handles, the transfer counters and the
  /// GPS-valid property; `captured` survives
  /// (research/protocol/gr2-http-api.md §2.1, §5.5, §6.4).
  void reset() {
    _generation++;
    for (final session in _liveSessions.values) {
      session.close();
    }
    _liveSessions.clear();
    for (final stream in _changeStreams.values) {
      unawaited(stream.close());
    }
    _changeStreams.clear();
    _liveConnection = null;
    _changesConnection = null;
    _photos.reset();
    camera.properties.set(Gr2Property.webGps, 0);
  }

  /// The end of a timed `shoot/start` (`FUN_a02bfa9c`, `FUN_a02b525a`;
  /// research/protocol/gr2-http-api.md §8.3): after [duration] the stop is
  /// posted, `captured` cleared and the camera fields answered (mask
  /// `0x8200`). A client that leaves meanwhile does not cancel the stop; a
  /// power-off does \[inferred\]. The firmware's web API task sleeps
  /// through the wait and serves nothing else; the emulator keeps serving
  /// other requests \[design\]. [close] cancels the wait and hangs up.
  Future<WebAnswer Function()> _timedStop(Duration duration) {
    final boots = _boots;
    final answer = Completer<WebAnswer Function()>();
    late final Timer timer;
    timer = Timer(duration, () {
      _timedStops.remove(timer);
      if (boots != _boots || !camera.power.powered) {
        answer.complete(() => const WebHangUp());
        return;
      }
      camera.capture.post(IntMessage.captureStop);
      answer.complete(() {
        _captured = false;
        return WebJson(propsReply(0x8200, _snapshot()));
      });
    });
    _timedStops[timer] = answer;
    return answer.future;
  }

  /// A power-on restarts the frame counter of the generated picture,
  /// forgets the last capture and ends a timed `shoot/start` still
  /// waiting \[design\]. The handles, counters and loader slots the
  /// firmware's boot initializes (`FUN_a02bd054`) are cleared by the web
  /// service stop the composition runs at power-off and by the start
  /// before the next listen ([reset]).
  void _boot() {
    _boots++;
    _captured = false;
    _frame = 0;
  }

  /// Cancels subscriptions and streams without disposing the camera.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    for (final MapEntry(key: timer, value: answer) in _timedStops.entries) {
      timer.cancel();
      answer.complete(() => const WebHangUp());
    }
    _timedStops.clear();
    reset();
    await _events.cancel();
    await _power.cancel();
  }
}
