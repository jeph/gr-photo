import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:gr2_emulator/src/camera/camera.dart';
import 'package:gr2_emulator/src/camera/capture.dart';
import 'package:gr2_emulator/src/camera/card.dart';
import 'package:gr2_emulator/src/camera/change.dart';
import 'package:gr2_emulator/src/camera/options.dart';
import 'package:gr2_emulator/src/camera/power.dart';
import 'package:gr2_emulator/src/camera/property.dart';
import 'package:test/test.dart';

// Deliberately test-only bytes: production must supply generated media.
class _Recorder implements CaptureRecorder {
  final jobs = <CaptureJob>[];

  @override
  DcfMetadata metadata(CaptureJob job) {
    jobs.add(job);
    return const DcfMetadata();
  }

  @override
  DcfByteSource file(CaptureJob job, DcfFileKind kind, DcfMetadata metadata) =>
      MemoryByteSource(Uint8List.fromList([kind.bit, 42]));
}

Gr2Camera _camera(
  FakeAsync async, {
  CameraOptions options = const CameraOptions(),
  Map<Gr2Property, int> initial = const {},
  _Recorder? recorder,
}) => Gr2Camera(
  recorder: recorder ?? _Recorder(),
  options: options,
  initial: initial,
  clock: async.getClock(DateTime(2020)).now,
  elapsedClock: () => async.elapsed,
);

void _close(Gr2Camera camera, FakeAsync async) {
  unawaited(camera.dispose());
  async.flushMicrotasks();
  expect(async.pendingTimers, isEmpty);
}

void main() {
  test('COLOR_MODE evaluates without overwriting raw slot', () async {
    final properties = PropertyStore()
      ..setRaw(0x2d, 99)
      ..setRaw(0x2c, 3);
    expect(properties.getEvaluated(0x2d), 3);
    expect(properties.getRaw(0x2d), 99);
    properties.setRaw(0x2b, 7);
    expect(properties.get(Gr2Property.colorMode), 7);
    properties.setRaw(0x2b, 0);
    expect(properties.get(Gr2Property.colorMode), 3);
    await properties.dispose();
  });

  test('raw IDs retain signed words and nested notifications', () async {
    final properties = PropertyStore();
    final changes = <int>[];
    final messages = <int>[];
    properties.changes.listen((event) {
      changes.add(event.id);
      if (event.id == 0x350) properties.setRaw(0x351, 7);
    });
    properties.messages.listen((event) => messages.add(event.id));
    properties.setRaw(0x350, 0xffffffff);
    expect(properties.getRaw(0x350), -1);
    expect(properties.getRaw(0x351), 7);
    expect(changes, [0x350, 0x351]);
    properties.locked(() {
      properties
        ..setString(Gr2Property.wifiSsid, 'TEST')
        ..setString(Gr2Property.wifiPassword, 'PASSWORD')
        ..set(Gr2Property.wifiChannel, 6);
    });
    expect(messages, [0x208]);
    expect(properties.getBytes(Gr2Property.wifiSsid).take(5), [
      84,
      69,
      83,
      84,
      0,
    ]);
    await properties.dispose();
  });

  test('single capture posts before focus, exposure and storage', () {
    fakeAsync((async) {
      final camera = _camera(async);
      final events = <ChangeEvent>[];
      camera.changes.listen(events.add);
      expect(camera.capture.shoot().accepted, isTrue);
      expect(camera.capture.focusLocked, isFalse);
      async.elapse(const Duration(milliseconds: 300));
      expect(camera.capture.focused, isTrue);
      async.elapse(const Duration(milliseconds: 50));
      expect(camera.capture.busy, isTrue);
      async.elapse(const Duration(milliseconds: 200));
      expect(camera.capture.busy, isFalse);
      expect(camera.storages.database.count, 0);
      async.elapse(const Duration(milliseconds: 800));
      expect(camera.storages.database.count, 1);
      expect(events.map((e) => e.runtimeType), [
        CameraChange,
        CameraChange,
        StorageChange,
      ]);
      expect(
        camera.storages.database.latest!.files[DcfFileKind.jpeg]!.read(0, 2),
        [1, 42],
      );
      _close(camera, async);
    });
  });

  test('firmware single/start gates and tracking focus refusals', () {
    fakeAsync((async) {
      final camera = _camera(async);
      expect(camera.capture.shootStart().accepted, isFalse);
      expect(camera.capture.shootFinish().accepted, isFalse);
      expect(camera.capture.focusUnlock().accepted, isFalse);
      camera.properties.set(Gr2Property.focus, FocusSetting.tracking);
      expect(camera.capture.shoot(pos: 1).accepted, isFalse);
      expect(camera.capture.focusLock(pos: 1).accepted, isFalse);
      expect(camera.capture.zoom(liveViewOpen: false).accepted, isFalse);
      expect(camera.capture.zoom(liveViewOpen: true).accepted, isTrue);
      camera.properties.set(Gr2Property.contMode, ContMode.continuous);
      expect(camera.capture.shoot().accepted, isFalse);
      expect(camera.capture.shootStart(afOn: false, pos: 1).accepted, isTrue);
      camera.power.powerOff();
      async.elapse(const Duration(seconds: 3));
      expect(camera.storages.database.count, 0);
      _close(camera, async);
    });
  });

  // FUN_a02bf98e / FUN_a02bf9d2 (research/protocol/gr2-http-api.md §8.2):
  // `shoot` with af=on is refused in system mode 9, with or without
  // `pos`. A recording holds mode 9; turning the dial to P meanwhile
  // makes the single-frame condition true, so only the mode check refuses.
  test('shoot with af=on is refused in system mode 9', () {
    fakeAsync((async) {
      final camera = _camera(async)..setModeDial(ShootingMode.movie);
      async.elapse(const Duration(seconds: 1));
      expect(camera.capture.shootStart(afOn: false).accepted, isTrue);
      async.elapse(const Duration(seconds: 1));
      expect(camera.capture.recording, isTrue);
      camera.setModeDial(ShootingMode.p);
      expect(camera.inMovie, isTrue);
      expect(camera.capture.singleFrame, isTrue);
      expect(camera.capture.shoot().accepted, isFalse);
      expect(camera.capture.shoot(pos: 1).accepted, isFalse);
      expect(camera.capture.shoot(afOn: false).accepted, isTrue);
      camera.power.powerOff();
      async.elapse(const Duration(seconds: 3));
      _close(camera, async);
    });
  });

  // FUN_a02bfcd8 (research/protocol/gr2-http-api.md §8.1): an interval
  // composite run (PROPID_SHOOTING_SEQUENCE 2) makes the single-frame
  // condition false, so `shoot` is refused and `shoot/start` and
  // `shoot/finish` pass it. The release then takes no picture: the control
  // task queues JOBID_INTVL_RESET instead (§8.2, FUN_a00c4dc0).
  test('an interval composite run refuses shoot and admits start and '
      'finish', () {
    fakeAsync((async) {
      final camera = _camera(async);
      camera.properties.set(
        Gr2Property.shootingSequence,
        ShootingSequence.intervalComposite,
      );
      expect(camera.capture.singleFrame, isFalse);
      expect(camera.capture.shoot().accepted, isFalse);
      expect(camera.capture.shootFinish().accepted, isTrue);
      expect(camera.capture.shootStart(afOn: false).accepted, isTrue);
      final stored = camera.storages.database.count;
      async.elapse(const Duration(seconds: 5));
      expect(camera.storages.database.count, stored);
      camera.power.powerOff();
      async.elapse(const Duration(seconds: 3));
      _close(camera, async);
    });
  });

  // research/protocol/gr2-http-api.md §8.1: 0xa02bfce4-0xa02bfcfa and the
  // handlers, for example at 0xa02bf92e, 0xa02bf96c, 0xa02bf99c and
  // 0xa02bf9ec, compare the mode, drive, sequence, system mode and focus
  // settings on their low byte.
  test('shoot and focus gates compare settings on their low byte', () {
    fakeAsync((async) {
      final camera = _camera(async);
      final properties = camera.properties;
      for (final (property, value) in [
        (Gr2Property.shootingMode, ShootingMode.movie),
        (Gr2Property.contMode, ContMode.continuous),
        (Gr2Property.shootingSequence, ShootingSequence.intervalComposite),
      ]) {
        final previous = properties.get(property);
        properties.set(property, 0x100 | value);
        expect(camera.capture.shoot().accepted, isFalse, reason: '$property');
        properties.set(property, previous);
      }
      properties.set(Gr2Property.focus, 0x100 | FocusSetting.tracking);
      expect(camera.capture.focusLock(pos: 1).accepted, isFalse);
      expect(camera.capture.shoot(pos: 1).accepted, isFalse);
      properties
        ..set(Gr2Property.focus, 0)
        ..set(Gr2Property.systemMode, 0x100 | SystemMode.movie);
      expect(camera.capture.focusLock().accepted, isFalse);
      expect(camera.capture.shoot().accepted, isFalse);
      camera.power.powerOff();
      async.elapse(const Duration(seconds: 3));
      _close(camera, async);
    });
  });

  test('continuous finish lets current frame store and stops later frames', () {
    fakeAsync((async) {
      final camera = _camera(async, initial: {Gr2Property.contMode: 1});
      camera.capture.shootStart();
      async.elapse(const Duration(milliseconds: 400));
      expect(camera.capture.busy, isTrue);
      expect(camera.capture.shootFinish().accepted, isTrue);
      async.elapse(const Duration(seconds: 3));
      expect(camera.storages.database.count, 1);
      expect(camera.capture.busy, isFalse);
      _close(camera, async);
    });
  });

  test('custom selftimer repeats and returns sequence to normal', () {
    fakeAsync((async) {
      final camera = _camera(
        async,
        initial: {
          Gr2Property.selfTimer: 3,
          Gr2Property.selfNumPics: 2,
          Gr2Property.selfIntvl: 1,
        },
      );
      camera.capture.shoot();
      async.elapse(const Duration(milliseconds: 999));
      expect(camera.properties.get(Gr2Property.shootingSequence), 1);
      expect(camera.storages.database.count, 0);
      async.elapse(const Duration(seconds: 4));
      expect(camera.storages.database.count, 2);
      expect(camera.properties.get(Gr2Property.shootingSequence), 0);
      _close(camera, async);
    });
  });

  test('selftimer reads 0 with continuous drive: the burst starts', () {
    fakeAsync((async) {
      final camera = _camera(
        async,
        initial: {Gr2Property.selfTimer: 1, Gr2Property.contMode: 1},
      );
      expect(camera.properties.getRaw(Gr2Property.selfTimer.id), 1);
      expect(camera.properties.get(Gr2Property.selfTimer), 0);
      expect(camera.capture.shootStart().accepted, isTrue);
      async.elapse(const Duration(milliseconds: 400));
      expect(camera.capture.busy, isTrue);
      expect(
        camera.properties.get(Gr2Property.shootingSequence),
        ShootingSequence.normal,
      );
      camera.capture.shootFinish();
      async.elapse(const Duration(seconds: 2));
      expect(camera.storages.database.count, 1);
      _close(camera, async);
    });
  });

  test('selftimer reads 0 in movie mode: recording starts at once', () {
    fakeAsync((async) {
      final camera = _camera(async, initial: {Gr2Property.selfTimer: 2})
        ..setModeDial(ShootingMode.movie);
      expect(camera.properties.get(Gr2Property.selfTimer), 0);
      expect(camera.capture.shootStart().accepted, isTrue);
      async.elapse(const Duration(milliseconds: 100));
      expect(camera.capture.recording, isTrue);
      expect(
        camera.properties.get(Gr2Property.shootingSequence),
        ShootingSequence.normal,
      );
      camera.capture.shootFinish();
      async.elapse(const Duration(seconds: 2));
      expect(camera.storages.database.count, 1);
      _close(camera, async);
    });
  });

  test('interval drive shoots every PROPID_INTVL_SH_SEC until finish', () {
    fakeAsync((async) {
      final camera = _camera(
        async,
        initial: {
          Gr2Property.contMode: ContMode.interval,
          Gr2Property.intvlShSec: 5,
        },
      );
      expect(camera.capture.shoot().accepted, isFalse);
      expect(camera.capture.shootStart().accepted, isTrue);
      async.elapse(const Duration(milliseconds: 400));
      expect(
        camera.properties.get(Gr2Property.shootingSequence),
        ShootingSequence.intervalShot,
      );
      async.elapse(const Duration(seconds: 2));
      expect(camera.storages.database.count, 1);
      async.elapse(const Duration(seconds: 3));
      expect(camera.storages.database.count, 1);
      async.elapse(const Duration(seconds: 1));
      expect(camera.storages.database.count, 2);
      expect(camera.capture.shootFinish().accepted, isTrue);
      async.elapse(Duration.zero);
      expect(
        camera.properties.get(Gr2Property.shootingSequence),
        ShootingSequence.normal,
      );
      async.elapse(const Duration(seconds: 10));
      expect(camera.storages.database.count, 2);
      _close(camera, async);
    });
  });

  test('failed focus option refuses release without a stored frame', () {
    fakeAsync((async) {
      final camera = _camera(
        async,
        options: const CameraOptions(releaseOnFocusFailure: false),
      );
      camera.capture.nextAfResult = 1;
      camera.capture.shoot();
      async.elapse(const Duration(seconds: 2));
      expect(camera.storages.database.count, 0);
      expect(camera.capture.focusLocked, isFalse);
      _close(camera, async);
    });
  });

  test('RAW pair posts once or per file according to explicit option', () {
    for (final perFile in [false, true]) {
      fakeAsync((async) {
        final camera = _camera(
          async,
          options: CameraOptions(storageEventPerFile: perFile),
          initial: {Gr2Property.pictSize: 1},
        );
        final events = <StorageChange>[];
        camera.changes
            .where((event) => event is StorageChange)
            .cast<StorageChange>()
            .listen(events.add);
        camera.capture.shoot();
        async.elapse(const Duration(seconds: 3));
        expect(camera.storages.database.count, 1);
        expect(camera.storages.database.latest!.imgs, 5);
        expect(events.length, perFile ? 2 : 1);
        _close(camera, async);
      });
    }
  });

  test('poll priority remembers orientation and battery behind settings', () {
    fakeAsync((async) {
      final camera = _camera(async);
      final events = <ChangeEvent>[];
      camera.changes.listen(events.add);
      async.elapse(const Duration(seconds: 8));
      expect(events.map((e) => e.runtimeType), [
        CameraChange,
        OrientationChange,
        BatteryChange,
      ]);
      camera.properties
        ..set(Gr2Property.expComp, 32)
        ..set(Gr2Property.orientation, 2)
        ..set(Gr2Property.batteryLevel, 1);
      async.elapse(const Duration(seconds: 6));
      expect(
        events[4],
        isA<OrientationChange>().having((e) => e.ori, 'EXIF', 6),
      );
      expect(events[5], isA<BatteryChange>());
      _close(camera, async);
    });
  });

  test('the orientation line reads the low byte of the property', () {
    fakeAsync((async) {
      final camera = _camera(async);
      final events = <ChangeEvent>[];
      async.elapse(const Duration(seconds: 8));
      camera.changes.listen(events.add);
      camera.properties.set(Gr2Property.orientation, 0x102);
      async.elapse(const Duration(seconds: 2));
      expect(events, [
        isA<OrientationChange>().having((e) => e.ori, 'EXIF', 6),
      ]);
      _close(camera, async);
    });
  });

  test('a turned camera keeps its orientation in playback', () {
    // The getter FUN_a00dccc2 with VIDEO_MODE_LCD (1), the firmware's
    // value without a cable (research/protocol/gr2-http-api.md §10).
    fakeAsync((async) {
      final camera = _camera(async);
      final turns = <int>[];
      async.elapse(const Duration(seconds: 8));
      camera.changes.listen((e) {
        if (e is OrientationChange) turns.add(e.ori);
      });
      camera.properties.set(Gr2Property.orientation, 2);
      async.elapse(const Duration(seconds: 6));
      camera.power.showPlayback();
      async.elapse(const Duration(seconds: 6));
      expect(camera.properties.get(Gr2Property.orientation), 2);
      camera.power.showShooting();
      async.elapse(const Duration(seconds: 6));
      expect(turns, [6]);
      _close(camera, async);
    });
  });

  test('poller compares evaluated values, not raw writes', () {
    fakeAsync((async) {
      final camera = _camera(async);
      final events = <ChangeEvent>[];
      async.elapse(const Duration(seconds: 8));
      camera.changes.listen(events.add);
      // P leaves the aperture to the camera: AV reads AV_AUTO.
      camera.properties.set(Gr2Property.av, 160);
      async.elapse(const Duration(seconds: 2));
      expect(events, isEmpty);
      camera.setModeDial(ShootingMode.av);
      async.elapse(const Duration(seconds: 2));
      expect(events, [isA<CameraChange>()]);
      // Compensation beyond +4 EV reads +4 EV either way.
      camera.properties.set(Gr2Property.expComp, 300);
      async.elapse(const Duration(seconds: 2));
      expect(events, hasLength(2));
      camera.properties.set(Gr2Property.expComp, 400);
      async.elapse(const Duration(seconds: 2));
      expect(events, hasLength(2));
      expect(camera.properties.get(Gr2Property.expComp), 192);
      _close(camera, async);
    });
  });

  test('MAC credentials, association service and settings restart', () {
    fakeAsync((async) {
      final camera = _camera(async);
      final power = camera.power;
      expect(power.accessPointConfig.ssid, 'RICOH_005301');
      expect(power.accessPointConfig.passphrase, '5E005301');
      // gr2-connection.md §2.1: FUN_a00e5ba2 sets the channel to 1.
      expect(power.accessPointConfig.channel, 1);
      power.setWifiFromMenu(on: true);
      expect(power.webServiceRunning, isFalse);
      async.elapse(const Duration(seconds: 2));
      expect(power.stationJoined('00:00:5E:00:53:01'), isTrue);
      expect(power.webServiceRunning, isTrue);
      camera.properties.set(Gr2Property.webGps, 1);
      camera.setAccessPoint(
        ssid: 'CHANGED',
        passphrase: 'PASSWORD',
        channel: 6,
      );
      // The system task gets the change message after the writer's turn.
      expect(power.accessPointUp, isTrue);
      expect(power.webServiceRunning, isTrue);
      async.elapse(Duration.zero);
      expect(power.accessPointUp, isFalse);
      expect(power.webServiceRunning, isFalse);
      // The web API task's stop job clears it (FUN_a02b563e), not the
      // request.
      expect(camera.hasWebPosition, isTrue);
      async.elapse(const Duration(milliseconds: 2100));
      expect(power.accessPointUp, isTrue);
      expect(power.accessPointConfig.channel, 6);
      _close(camera, async);
    });
  });

  // research/protocol/gr2-connection.md §2.2: the setter compares each
  // property on its own (FUN_a003759e), and the passphrase and the
  // channel carry change message 0x208 like the name, so a write that
  // changes only one of them restarts the access point too.
  for (final (name, passphrase, channel) in [
    ('passphrase', 'CHANGED1', 1),
    ('channel', '5E005301', 6),
  ]) {
    test('a settings write changing only the $name restarts Wi-Fi', () {
      fakeAsync((async) {
        final camera = _camera(async);
        final power = camera.power..setWifiFromMenu(on: true);
        async.elapse(const Duration(seconds: 2));
        expect(power.stationJoined('00:00:5E:00:53:01'), isTrue);
        camera.setAccessPoint(
          ssid: 'RICOH_005301',
          passphrase: passphrase,
          channel: channel,
        );
        async.elapse(Duration.zero);
        expect(power.accessPointUp, isFalse);
        expect(power.stations, isEmpty);
        async.elapse(const Duration(milliseconds: 2100));
        expect(power.accessPointUp, isTrue);
        expect(power.accessPointConfig.passphrase, passphrase);
        expect(power.accessPointConfig.channel, channel);
        _close(camera, async);
      });
    });
  }

  test('Wi-Fi is off after a power cycle with Wi-Fi on', () {
    // research/protocol/gr2-connection.md §1, §3.1: PROPID_WIFI is not
    // saved, so an ordinary power-on leaves the access point down.
    fakeAsync((async) {
      final camera = _camera(async);
      final power = camera.power..setWifiFromMenu(on: true);
      async.elapse(const Duration(seconds: 3));
      expect(power.accessPointUp, isTrue);
      power.powerOff();
      async.elapse(const Duration(seconds: 3));
      power.powerOn();
      async.elapse(const Duration(seconds: 3));
      expect(camera.properties.get(Gr2Property.wifi), 0);
      expect(power.accessPointUp, isFalse);
      expect(power.webServiceRunning, isFalse);
      _close(camera, async);
    });
  });

  test('the station list refuses joins and leaves that change nothing', () {
    // FUN_a00419a4 ignores a repeated join and an unknown leave; the
    // driver takes eight stations at most.
    fakeAsync((async) {
      final camera = _camera(async);
      final power = camera.power;
      String mac(int last) =>
          '00:00:5E:00:53:${last.toRadixString(16).padLeft(2, '0')}';
      expect(power.stationJoined(mac(1)), isFalse);
      power.setWifiFromMenu(on: true);
      async.elapse(const Duration(seconds: 2));
      expect(power.stationJoined(mac(1)), isTrue);
      expect(power.stationJoined(mac(1)), isFalse);
      expect(power.stationLeft(mac(2)), isFalse);
      expect(power.webServiceRunning, isTrue);
      for (var i = 2; i <= 8; i++) {
        expect(power.stationJoined(mac(i)), isTrue);
      }
      expect(power.stationJoined(mac(9)), isFalse);
      expect(power.stations, hasLength(8));
      // One leave per listed station ends the web service, after the
      // refused second join of mac(1) added nothing.
      for (var i = 1; i <= 7; i++) {
        expect(power.stationLeft(mac(i)), isTrue);
      }
      expect(power.webServiceRunning, isTrue);
      expect(power.stationLeft(mac(8)), isTrue);
      expect(power.stationLeft(mac(8)), isFalse);
      async.elapse(Duration.zero);
      expect(power.webServiceRunning, isFalse);
      _close(camera, async);
    });
  });

  test('resending the current access point settings restarts nothing', () {
    // research/protocol/gr2-connection.md §1, §2.2, §3.2: FUN_a003759e
    // posts 0x208 only for a value that differs from the stored one.
    fakeAsync((async) {
      final camera = _camera(async);
      final power = camera.power..setWifiFromMenu(on: true);
      async.elapse(const Duration(seconds: 2));
      expect(power.stationJoined('00:00:5E:00:53:01'), isTrue);
      expect(power.webServiceRunning, isTrue);
      final events = <PowerEvent>[];
      power.events.listen(events.add);
      final config = power.accessPointConfig;
      camera.setAccessPoint(
        ssid: config.ssid,
        passphrase: config.passphrase,
        channel: config.channel,
      );
      expect(power.settingsChangePending, isFalse);
      async.elapse(const Duration(seconds: 3));
      expect(events, isEmpty);
      expect(power.accessPointUp, isTrue);
      expect(power.webServiceRunning, isTrue);
      expect(power.settingsChangePending, isFalse);
      _close(camera, async);
    });
  });

  test('a station joining during a shooting sequence takes effect at the '
      'next system mode change', () {
    // research/protocol/gr2-connection.md §2.2: the end of the sequence
    // posts no mode request; only JOBID_MODE_CHANGE recomputes the
    // connect mode.
    fakeAsync((async) {
      final camera = _camera(async, initial: {Gr2Property.selfTimer: 1});
      final power = camera.power;
      async.elapse(const Duration(seconds: 1));
      power.setWifiFromMenu(on: true);
      async.elapse(const Duration(seconds: 3));
      expect(camera.capture.shoot().accepted, isTrue);
      async.elapse(const Duration(seconds: 1));
      expect(
        camera.properties.get(Gr2Property.shootingSequence),
        ShootingSequence.selfTimer,
      );
      expect(power.stationJoined('00:00:5E:00:53:02'), isTrue);
      expect(power.webServiceRunning, isFalse);
      async.elapse(const Duration(seconds: 12));
      expect(
        camera.properties.get(Gr2Property.shootingSequence),
        ShootingSequence.normal,
      );
      expect(power.webServiceRunning, isFalse);
      power.showPlayback();
      async.elapse(const Duration(seconds: 1));
      expect(power.webServiceRunning, isTrue);
      _close(camera, async);
    });
  });

  test('a station joining during a recording takes effect when the '
      'recording ends', () {
    // research/protocol/gr2-connection.md §2.2: the end of a movie is a
    // system mode change, and JOBID_MODE_CHANGE recomputes the connect
    // mode.
    fakeAsync((async) {
      final camera = _camera(async);
      final power = camera.power;
      async.elapse(const Duration(seconds: 1));
      power.setWifiFromMenu(on: true);
      async.elapse(const Duration(seconds: 3));
      camera.setModeDial(ShootingMode.movie);
      expect(camera.capture.shootStart().accepted, isTrue);
      async.elapse(const Duration(milliseconds: 500));
      expect(camera.capture.recording, isTrue);
      expect(power.stationJoined('00:00:5E:00:53:02'), isTrue);
      async.elapse(const Duration(seconds: 1));
      expect(power.webServiceRunning, isFalse);
      expect(camera.capture.shootFinish().accepted, isTrue);
      async.elapse(const Duration(seconds: 2));
      expect(camera.capture.recording, isFalse);
      expect(power.webServiceRunning, isTrue);
      _close(camera, async);
    });
  });

  test('a station joining during an interval run takes effect when a '
      'full medium ends the run', () {
    // research/protocol/gr2-connection.md §2.2: JOBID_INTVL_TIMER posts
    // 0x118 when there is no room for the next picture, and
    // FUN_a00c4dc0 stops the run and queues JOBID_MODE_CHANGE.
    fakeAsync((async) {
      final camera = _camera(
        async,
        initial: {
          Gr2Property.contMode: ContMode.interval,
          Gr2Property.intvlShSec: 5,
        },
      );
      final power = camera.power;
      async.elapse(const Duration(seconds: 1));
      power.setWifiFromMenu(on: true);
      async.elapse(const Duration(seconds: 3));
      final internal = camera.storages.internal;
      internal.usedBytes =
          internal.capacityBytes - 2 * const CameraOptions().jpegFrameBytes;
      camera.storages.refreshRemaining();
      expect(camera.capture.shootStart().accepted, isTrue);
      async.elapse(const Duration(seconds: 1));
      expect(power.stationJoined('00:00:5E:00:53:02'), isTrue);
      async.elapse(const Duration(seconds: 6));
      expect(camera.capture.busy, isTrue);
      expect(power.webServiceRunning, isFalse);
      async.elapse(const Duration(seconds: 10));
      expect(camera.storages.database.count, 2);
      expect(camera.capture.busy, isFalse);
      expect(power.webServiceRunning, isTrue);
      _close(camera, async);
    });
  });

  test('a held station change takes effect at a shooting setting change', () {
    // research/protocol/gr2-connection.md §2.2: message 0x201 in the
    // shooting screen runs JOBID_MODE_CHANGE for the current mode.
    fakeAsync((async) {
      final camera = _camera(async, initial: {Gr2Property.selfTimer: 1});
      final power = camera.power;
      async.elapse(const Duration(seconds: 1));
      power.setWifiFromMenu(on: true);
      async.elapse(const Duration(seconds: 3));
      expect(camera.capture.shoot().accepted, isTrue);
      async.elapse(const Duration(seconds: 1));
      expect(power.stationJoined('00:00:5E:00:53:02'), isTrue);
      async.elapse(const Duration(seconds: 12));
      expect(power.webServiceRunning, isFalse);
      camera.properties.set(Gr2Property.effect, 3);
      async.elapse(const Duration(seconds: 1));
      expect(power.webServiceRunning, isTrue);
      _close(camera, async);
    });
  });

  test('an access point stop applies a station change held by a sequence '
      'that ended by itself', () {
    // The WLAN stop path tells the station hook nobody is left even when
    // no station is listed (0xa0041f60-0xa0041fa0), and the hook re-runs
    // the mode change once the camera is not busy.
    fakeAsync((async) {
      final camera = _camera(async, initial: {Gr2Property.selfTimer: 1});
      final power = camera.power;
      async.elapse(const Duration(seconds: 1));
      power.setWifiFromMenu(on: true);
      async.elapse(const Duration(seconds: 3));
      expect(power.stationJoined('00:00:5E:00:53:02'), isTrue);
      async.elapse(const Duration(seconds: 1));
      expect(power.webServiceRunning, isTrue);
      expect(camera.capture.shoot().accepted, isTrue);
      async.elapse(const Duration(seconds: 1));
      expect(power.stationLeft('00:00:5E:00:53:02'), isTrue);
      async.elapse(const Duration(seconds: 12));
      expect(
        camera.properties.get(Gr2Property.shootingSequence),
        ShootingSequence.normal,
      );
      expect(power.webServiceRunning, isTrue);
      power.setWifiFromMenu(on: false);
      async.elapse(const Duration(seconds: 1));
      expect(power.webServiceRunning, isFalse);
      power.setWifiFromMenu(on: true);
      async.elapse(const Duration(seconds: 3));
      expect(power.accessPointUp, isTrue);
      expect(power.webServiceRunning, isFalse);
      _close(camera, async);
    });
  });

  test('a shooting setting change is not a pending Wi-Fi settings change', () {
    // research/protocol/gr2-connection.md §2.2: message 0x201 re-runs the
    // mode change and never restarts the access point, so the startup wait
    // does not wait for it.
    fakeAsync((async) {
      final camera = _camera(async);
      async.elapse(const Duration(seconds: 1));
      camera.properties.set(Gr2Property.effect, 3);
      expect(camera.power.settingsChangePending, isFalse);
      camera.properties.setString(Gr2Property.wifiSsid, 'CHANGED');
      expect(camera.power.settingsChangePending, isTrue);
      async.elapse(const Duration(seconds: 1));
      expect(camera.power.settingsChangePending, isFalse);
      _close(camera, async);
    });
  });

  test('an access point restart during a shooting sequence keeps the web '
      'service', () {
    fakeAsync((async) {
      final camera = _camera(async, initial: {Gr2Property.selfTimer: 1});
      final power = camera.power;
      async.elapse(const Duration(seconds: 1));
      power.setWifiFromMenu(on: true);
      async.elapse(const Duration(seconds: 3));
      expect(power.stationJoined('00:00:5E:00:53:02'), isTrue);
      expect(power.webServiceRunning, isTrue);
      expect(camera.capture.shoot().accepted, isTrue);
      async.elapse(const Duration(seconds: 1));
      expect(
        camera.properties.get(Gr2Property.shootingSequence),
        ShootingSequence.selfTimer,
      );
      camera.setAccessPoint(
        ssid: 'CHANGED',
        passphrase: 'PASSWORD',
        channel: 6,
      );
      async.elapse(Duration.zero);
      expect(power.accessPointUp, isFalse);
      expect(power.webServiceRunning, isTrue);
      async.elapse(const Duration(milliseconds: 2100));
      expect(power.accessPointUp, isTrue);
      expect(power.stationJoined('00:00:5E:00:53:02'), isTrue);
      expect(power.webServiceRunning, isTrue);
      async.elapse(const Duration(seconds: 12));
      expect(
        camera.properties.get(Gr2Property.shootingSequence),
        ShootingSequence.normal,
      );
      expect(power.webServiceRunning, isTrue);
      _close(camera, async);
    });
  });

  test('finish powers off in a later turn', () {
    fakeAsync((async) {
      final camera = _camera(async);
      camera.power.finishFromWeb();
      expect(camera.power.powered, isTrue);
      async.elapse(Duration.zero);
      expect(camera.power.powered, isFalse);
      _close(camera, async);
    });
  });

  test('clock set follows injected time without changing host clock', () {
    fakeAsync((async) {
      final camera = _camera(async);
      camera.clock.set(DateTime(2026, 11, 20, 1, 2, 3));
      async.elapse(const Duration(seconds: 7));
      expect(camera.clock.now, DateTime.utc(2026, 11, 20, 1, 2, 10));
      expect(() => camera.clock.set(DateTime(2128)), throwsArgumentError);
      _close(camera, async);
    });
  });

  test("the host's daylight-saving change does not move the clock", () async {
    // The RTC counts fields without a zone (`FUN_a00341ee`); New York's
    // clocks jump from 02:00 to 03:00 on 2027-03-14.
    final result = await Process.run(
      Platform.resolvedExecutable,
      ['run', 'test/camera/support/clock_probe.dart'],
      environment: {'TZ': 'America/New_York'},
      stdoutEncoding: utf8,
    );
    expect(result.exitCode, 0, reason: '${result.stderr}');
    expect(const LineSplitter().convert(result.stdout as String), [
      '2027-03-14T02:00:30.000Z',
      '2027-03-14T02:00:30.000Z',
    ]);
  });
}
