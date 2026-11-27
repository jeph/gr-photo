import 'dart:async';

import 'package:gr2_emulator/src/camera/change.dart';
import 'package:gr2_emulator/src/camera/property.dart';

/// The watcher task of the web API (`FUN_a02a8a6e`).
///
/// It waits on its own message queue with a timeout of 2000 ms
/// (`FUN_a0036278`). A message that arrives only restarts the wait. On a
/// timeout it reads, under the property lock, the battery level, the
/// orientation and the ten watched settings (table `0xa03392d8`), and
/// posts **at most one** message to the handler task:
///
/// 1. any of the ten differs from the copy at `0xa0718128` → `camera`
///    (`0x25004006`); every copy is brought up to date;
/// 2. else the orientation flag is set → `orientation` (`0x25004008`)
///    with the value read in this cycle; the flag is cleared;
/// 3. else the battery flag is set → `battery` (`0x25004007`); the flag
///    is cleared;
/// 4. else, when the heartbeat word is set (`FUN_a02b4c20`), the
///    heartbeat (`0x25004009`). The emulator sends no heartbeat
///    \[design\] (`research/protocol/gr2-http-api.md` §10).
///
/// The battery and orientation flags are set whenever the value differs
/// from the one remembered (state block `0xa0389b60`) and stay set until
/// their message goes out, so a change that loses to a higher priority is
/// reported one cycle later, not lost.
///
/// The task is created with the media task at boot and runs whether or
/// not the web service does; messages nobody listens to are dropped by
/// the web layer.
class ChangePoller {
  /// A poller on the property database.
  new(this._properties, {this.period = const Duration(milliseconds: 2000)});

  /// The ten settings compared each cycle, in the firmware's order
  /// (`0xa03392d8`).
  static const List<Gr2Property> watched = [
    Gr2Property.av,
    Gr2Property.tv,
    Gr2Property.sv,
    Gr2Property.expComp,
    Gr2Property.wb,
    Gr2Property.shootingMode,
    Gr2Property.contMode,
    Gr2Property.shootingSequence,
    Gr2Property.pictSize,
    Gr2Property.pictAspect,
  ];

  final PropertyStore _properties;
  final _events = StreamController<ChangeEvent>.broadcast(sync: true);
  Timer? _timer;

  // The state block at `0xa0389b60` holds −1 for both remembered values
  // in the image, and the ten copies sit in zeroed memory.
  int _battery = -1;
  int _orientation = -1;
  bool _batteryPending = false;
  bool _orientationPending = false;
  final _copies = List<int>.filled(watched.length, 0);

  /// The queue timeout: 2000 ms in the firmware.
  final Duration period;

  /// What each cycle reports.
  Stream<ChangeEvent> get events => _events.stream;

  /// Starts the task as a boot does: nothing remembered, so the first
  /// three cycles report `camera`, `orientation` and `battery` (the
  /// remembered values differ from any real one).
  void start() {
    stop();
    _battery = -1;
    _orientation = -1;
    _batteryPending = false;
    _orientationPending = false;
    _copies.fillRange(0, _copies.length, 0);
    _arm();
  }

  /// Stops the task (power off).
  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  /// Brings every remembered value up to date without reporting, for a
  /// caller that wants a quiet start \[design\].
  void settle() {
    _battery = _properties.get(Gr2Property.batteryLevel);
    _orientation = _properties.get(Gr2Property.orientation);
    _batteryPending = false;
    _orientationPending = false;
    for (var index = 0; index < watched.length; index++) {
      _copies[index] = _properties.get(watched[index]);
    }
  }

  /// Stops the task and closes [events].
  Future<void> dispose() async {
    stop();
    await _events.close();
  }

  void _arm() => _timer = Timer(period, _cycle);

  void _cycle() {
    _arm();
    final battery = _properties.get(Gr2Property.batteryLevel);
    final orientation = _properties.get(Gr2Property.orientation);
    if (battery != _battery) {
      _battery = battery;
      _batteryPending = true;
    }
    if (orientation != _orientation) {
      _orientation = orientation;
      _orientationPending = true;
    }
    var changed = false;
    for (var index = 0; index < watched.length; index++) {
      final value = _properties.get(watched[index]);
      if (_copies[index] != value) {
        _copies[index] = value;
        changed = true;
      }
    }
    if (changed) {
      _events.add(const CameraChange());
    } else if (_orientationPending) {
      _orientationPending = false;
      // The orientation job reads only the low byte (`FUN_a02b5738`).
      _events.add(OrientationChange(Orientation.exifOf(orientation & 0xff)));
    } else if (_batteryPending) {
      _batteryPending = false;
      _events.add(const BatteryChange());
    }
  }
}
