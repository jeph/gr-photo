import 'dart:async';
import 'dart:io';

import 'package:gr2_emulator/src/camera/camera.dart';
import 'package:gr2_emulator/src/camera/card.dart';
import 'package:gr2_emulator/src/camera/options.dart';
import 'package:gr2_emulator/src/camera/power.dart';
import 'package:gr2_emulator/src/camera/property.dart';
import 'package:gr2_emulator/src/card_content/card_content.dart';
import 'package:gr2_emulator/src/httpd/gr2_httpd.dart';
import 'package:gr2_emulator/src/httpd/httpd_options.dart';
import 'package:gr2_emulator/src/httpd/httpd_trace.dart';
import 'package:gr2_emulator/src/media/media_options.dart';
import 'package:gr2_emulator/src/webapi/web_api.dart';
import 'package:gr2_emulator/src/webapi/web_api_options.dart';

/// Initial state of the standalone camera, not a firmware boot setting.
enum Gr2InitialState {
  /// Power is off; only the testing control port can wake it.
  off,

  /// Normal camera boot: power on, Wi-Fi off.
  on,

  /// Power on followed by enabling Wi-Fi in the camera's menu.
  wifi,
}

/// Composition settings for the standalone tool, all \[design\].
final class Gr2EmulatorOptions {
  /// Defaults serve synthetic photos on loopback, on an available port.
  const new({
    this.bind = '127.0.0.1',
    this.port = 0,
    this.initialState = Gr2InitialState.wifi,
    this.automaticStation = true,
    this.macAddress = Gr2Camera.syntheticMacAddress,
    this.serialNumber = 0x01234567,
    this.firmwareVersion = 0x03000000,
    this.generatedPictures = 8,
    this.dcimPath,
    this.camera = const CameraOptions(),
    this.httpd = const Gr2HttpdOptions(
      acceptedHosts: [
        cameraHostName,
        '127.0.0.1',
        '[::1]',
        'localhost',
        '10.0.2.2',
      ],
    ),
    this.media = const MediaOptions(),
    this.webApi = const WebApiOptions(),
  });

  /// Numeric listener address; no host DNS lookup is needed.
  final String bind;

  /// Camera listener port; zero chooses one once and retains it on restart.
  final int port;

  /// Initial physical actions.
  final Gr2InitialState initialState;

  /// Simulate one station joining whenever the access point starts.
  ///
  /// The firmware starts its web service after a station joins. A host
  /// TCP connection is not a radio association; this bridge makes the tool
  /// reachable without a separate control call. Disable it to test joins.
  final bool automaticStation;

  /// Six synthetic WLAN address bytes, also used for default credentials.
  final List<int> macAddress;

  /// Eight decimal digits packed in BCD, the serial property format.
  final int serialNumber;

  /// Firmware version property, major/minor in its two highest bytes.
  final int firmwareVersion;

  /// Number of generated DCF objects when [dcimPath] is absent. Their
  /// bytes are generated when first read and held in a bounded cache.
  final int generatedPictures;

  /// DCIM directory to import, read and never written; captures remain in
  /// memory. Files lacking what the firmware extracts are served with
  /// fallbacks \[design\] (`populateDirectoryCard`).
  final String? dcimPath;

  /// Camera timing and unresolved hardware choices.
  final CameraOptions camera;

  /// Raw HTTP daemon limits and unresolved transport choices.
  final Gr2HttpdOptions httpd;

  /// Generated image formats and sizes.
  final MediaOptions media;

  /// Web API policy and generated live view settings.
  final WebApiOptions webApi;
}

/// A standalone GR II network endpoint and its simulated physical controls.
///
/// The listener follows both radio availability and web-service events.
/// When the access point stops, for Wi-Fi off or a settings restart, the
/// listener and every client socket close at once, whatever the web
/// service does, as a phone loses a camera whose radio is down; the
/// listener opens again when the access point is back and the web service
/// still runs (research/protocol/gr2-connection.md §2.2, §3) \[design\].
final class Gr2Emulator {
  /// Builds the model without opening sockets or powering it on.
  ///
  /// [importReport] gets one line for each file of
  /// [Gr2EmulatorOptions.dcimPath] that needed a fallback (default:
  /// standard output).
  factory({
    Gr2EmulatorOptions options = const Gr2EmulatorOptions(),
    DateTime Function() clock = DateTime.now,
    HttpdTrace? trace,
    void Function(String line) importReport = _printLine,
  }) {
    if (options.port < 0 || options.port > 65535) {
      throw ArgumentError.value(options.port, 'port', 'expected 0..65535');
    }
    if (options.generatedPictures < 0) {
      throw ArgumentError.value(
        options.generatedPictures,
        'generatedPictures',
        'must be nonnegative',
      );
    }
    final address = InternetAddress(options.bind);
    final camera = Gr2Camera(
      options: options.camera,
      clock: clock,
      macAddress: List.unmodifiable(options.macAddress),
      recorder: GeneratedCaptureRecorder(options: options.media),
      poweredOn: false,
      initial: {
        Gr2Property.serialNumber: options.serialNumber,
        Gr2Property.appVersion: options.firmwareVersion,
      },
    );
    final webApi = Gr2WebApi(camera, options: options.webApi);
    return Gr2Emulator._(
      options,
      address,
      camera,
      webApi,
      Gr2Httpd(webApi, options: options.httpd, trace: trace),
      importReport,
    );
  }

  new _(
    this.options,
    this._address,
    this.camera,
    this.webApi,
    this.httpd,
    this._importReport,
  ) : _port = options.port;

  /// A documentation-range client identity; not a real phone.
  static const automaticStationMac = '00:00:5E:00:53:02';

  /// Configuration of this instance.
  final Gr2EmulatorOptions options;

  /// Camera model: physical controls, state and card slot.
  final Gr2Camera camera;

  /// Stateful firmware web API.
  final Gr2WebApi webApi;

  /// Raw socket daemon; callers normally use [start] and [close].
  final Gr2Httpd httpd;

  final InternetAddress _address;
  final void Function(String line) _importReport;
  final _failures = StreamController<(Object, StackTrace)>.broadcast();
  StreamSubscription<PowerEvent>? _powerEvents;
  Future<void> _operations = Future<void>.value();
  int _queuedOperations = 0;
  Future<void>? _closing;
  Completer<void>? _ready;
  bool _explicitlyStopped = false;
  (Object, StackTrace)? _lastFailure;
  StorageMedium? _card;
  bool _started = false;
  bool _serviceStarted = false;
  bool _closed = false;
  int _port;

  /// Last bound port, retained while the camera is off.
  int get port => _port;

  /// Whether the network endpoint is currently listening.
  bool get isListening => httpd.isRunning;

  /// Asynchronous listener failures. The executable treats them as fatal.
  Stream<(Object, StackTrace)> get failures => _failures.stream;

  /// Starts the simulation. Initial Wi-Fi waits for the listener (automatic
  /// station) or the access point (manual stations), judged on the current
  /// state once every queued lifecycle operation has run, and again when
  /// that wait ends. An explicit power/radio stop cancels the wait; a
  /// settings restart does not, even one during the first bind, right
  /// after the first access point start, or one whose change message the
  /// camera has not acted on yet. \[design\]
  Future<void> start() async {
    if (_closed || _started) {
      throw StateError('emulator already started/closed');
    }
    _started = true;
    _ready = options.initialState == Gr2InitialState.wifi
        ? Completer<void>()
        : null;
    // Observe readiness before an asynchronous bind can fail.
    final ready = _ready?.future;
    _powerEvents = camera.power.events.listen(_onPowerEvent);
    try {
      final path = options.dcimPath;
      final imported = path == null
          ? null
          : importDirectoryCard(
              path,
              options: options.media,
              report: _importReport,
            );
      final card = StorageMedium(
        capacityBytes: cardCapacity(
          imported?.usedBytes ?? generatedCardBytes(options.generatedPictures),
        ),
      );
      if (imported == null) {
        populateGeneratedCard(
          card,
          count: options.generatedPictures,
          options: options.media,
        );
      } else {
        imported.addTo(card);
      }
      _card = card;
      camera.storages.insertCard(card);
      if (options.initialState != Gr2InitialState.off) camera.power.powerOn();
      if (options.initialState == Gr2InitialState.wifi) {
        camera.power.setWifiFromMenu(on: true);
        await ready;
        await settle();
        // A settings restart can land after readiness was signalled and
        // before this resumes; wait for its replacement as well.
        while (!_closed && !_explicitlyStopped && !_upForStartup) {
          final again = _ready = Completer<void>();
          await again.future;
          await settle();
        }
      } else {
        await settle();
      }
    } on Object {
      await close();
      rethrow;
    }
  }

  /// Reinsert the original card after a control-port removal.
  void insertCard() {
    final card = _card;
    if (card == null) throw StateError('emulator has not started');
    camera.storages.insertCard(card);
  }

  /// Waits for already queued listener work and surfaces bind failures.
  /// Does not advance the camera's radio or capture timers.
  Future<void> settle() async {
    Future<void> pending;
    do {
      pending = _operations;
      await pending;
    } while (!identical(pending, _operations));
    final failure = _lastFailure;
    if (failure != null) Error.throwWithStackTrace(failure.$1, failure.$2);
  }

  void _onPowerEvent(PowerEvent event) {
    // Power-off and an access point stop close the listener and every
    // client socket now, before any queued lifecycle operation runs: no
    // request reaches a camera that is off or whose radio is down
    // (research/protocol/gr2-http-api.md §8.3,
    // research/protocol/gr2-connection.md §2.2).
    final halted = event is PoweredOff || event is AccessPointStopped
        ? (httpd.stop()..ignore())
        : null;
    _queuedOperations++;
    _operations = _operations
        .then((_) async {
          try {
            if (_closed) return;
            switch (event) {
              case WebServiceStopped():
                // The web service stop (`FUN_a02a8910`)
                // (research/protocol/gr2-http-api.md §2.1, §8.3).
                _serviceStarted = false;
                await httpd.stopAsJob(stopped: webApi.reset);
              case PoweredOff():
                // The web service stop posted before power-off already
                // reset the web API (`FUN_a029782a`).
                await halted;
                _explicitlyStopped = true;
                _markReady();
              case AccessPointStopped(:final restarting):
                // No traffic reaches the camera while its access point is
                // down (research/protocol/gr2-connection.md §2.2): the
                // listener and every client socket close now, while the
                // web service, if it still runs, keeps its state. Only a
                // final radio stop ends the startup wait; a settings
                // restart leaves it pending.
                await halted;
                if (!restarting) {
                  _explicitlyStopped = true;
                  _markReady();
                }
              case AccessPointStarted() || AccessPointRestarted():
                if (options.automaticStation && camera.power.accessPointUp) {
                  camera.power.stationJoined(automaticStationMac);
                }
                await _listenIfAvailable();
              case WebServiceStarted():
                await _listenIfAvailable();
              case PoweredOn():
                break;
            }
          } finally {
            _queuedOperations--;
          }
          // An operation can be stale: a settings restart may have stopped
          // the access point or queued a listener stop after its event.
          // Only the last queued operation sees the state startup waits for.
          if (_queuedOperations == 0 && _upForStartup) _markReady();
        })
        .onError<Object>((error, stack) {
          _lastFailure = (error, stack);
          _failures.add((error, stack));
          final ready = _ready;
          if (ready != null && !ready.isCompleted) {
            ready.completeError(error, stack);
          }
        });
  }

  /// Listens when the access point is up and the web service runs. A
  /// web service start clears the web handles, counters and loader slots
  /// ([Gr2WebApi.reset]; research/protocol/gr2-http-api.md §2.1);
  /// reopening after the access point came back keeps them, as the web
  /// service did not stop \[design\].
  Future<void> _listenIfAvailable() async {
    if (!_serviceAvailable || httpd.isRunning) return;
    if (!_serviceStarted) {
      webApi.reset();
      _serviceStarted = true;
    }
    await httpd.start(_address, _port);
    _port = httpd.port;
    _lastFailure = null;
  }

  bool get _serviceAvailable =>
      !_closed && camera.power.accessPointUp && camera.power.webServiceRunning;

  /// What initial Wi-Fi waits for: the access point, and for an automatic
  /// station also its listener, with no settings restart still to come.
  bool get _upForStartup =>
      !camera.power.settingsChangePending &&
      (options.automaticStation
          ? _serviceAvailable && httpd.isRunning
          : !_closed && camera.power.accessPointUp);

  void _markReady() {
    final ready = _ready;
    if (ready != null && !ready.isCompleted) ready.complete();
  }

  /// Releases every socket, subscription, camera timer and stream.
  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    _closed = true;
    await _powerEvents?.cancel();
    await httpd.stop();
    await webApi.close();
    await _operations;
    await camera.dispose();
    _markReady();
    await _failures.close();
  }
}

/// Capacity of the simulated SD card, independent of fixture byte sizes.
/// Generated pictures or imported files that count more than half of it
/// double it until half stays free \[design\] ([cardCapacity]).
const int _cardCapacityBytes = 32 * 1024 * 1024 * 1024;

/// The capacity of a card whose content counts [usedBytes] (generated
/// objects: [generatedCardBytes]; imported files: their lengths): 32 GiB,
/// doubled until that content fills at most half of it, so captures still
/// fit and `remain` stays above zero \[design\]. A real card does not grow;
/// this keeps a large `--pictures` or `--dcim` library a card that can
/// exist. [usedBytes] runs from 0 to [maxCardContentBytes], so the doubled
/// card stays below 2^63.
int cardCapacity(int usedBytes) {
  RangeError.checkValueInInterval(
    usedBytes,
    0,
    maxCardContentBytes,
    'usedBytes',
  );
  final needed = 2 * usedBytes;
  var grown = _cardCapacityBytes;
  while (grown < needed) {
    grown *= 2;
  }
  return grown;
}

void _printLine(String line) => stdout.writeln(line);
