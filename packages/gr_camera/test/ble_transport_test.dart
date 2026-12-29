import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gr_camera/src/platform/ble_transport.dart';
import 'package:gr_protocol/gr_protocol.dart';
import 'package:universal_ble/universal_ble.dart';

/// Records scan start/stop, connects, MTU requests, disconnects and
/// notification switches; every other platform call is unexpected. Set
/// [stopGate] to hold `stopScan`, [startGate], [connectGate], [mtuGate] or
/// [notifyGate] to hold those calls until the gate completes.
///
/// [report] turns the phone's Bluetooth off, on or anything in between. As
/// on a phone, that ends the scan and every link without saying so for
/// each. [refusesWhileOff] says how the platform takes a scan while
/// Bluetooth is not on: Android refuses it, CoreBluetooth ignores it.
final class _FakePlatform extends UniversalBlePlatform {
  int starts = 0;
  int stops = 0;
  final calls = <String>[];

  /// The services and Android scan mode of every scan started.
  final filters = <List<String>>[];
  final modes = <AndroidScanMode?>[];

  /// While set, the next `startScan` fails with it.
  Error? startError;
  Completer<void>? startGate;
  Completer<void>? stopGate;
  Completer<void>? connectGate;
  Completer<void>? mtuGate;
  Completer<void>? notifyGate;
  final _connected = <String>{};
  AvailabilityState _state = AvailabilityState.poweredOn;
  bool refusesWhileOff = true;

  /// The platform delivers advertisements now.
  bool scanning = false;

  void report(AvailabilityState state) {
    _state = state;
    if (state != AvailabilityState.poweredOn) {
      scanning = false;
      _connected.clear();
    }
    updateAvailability(state);
  }

  /// [device] advertises, which only a running scan hears.
  void advertise(BleDevice device) {
    if (scanning) updateScanResult(device);
  }

  /// Throws or returns whether Bluetooth is on.
  bool _on() {
    if (_state == AvailabilityState.poweredOn) return true;
    if (!refusesWhileOff) return false;
    throw UniversalBleException(
      code: UniversalBleErrorCode.bluetoothNotEnabled,
      message: 'Bluetooth not enabled',
    );
  }

  /// Whether notifications are on, per characteristic.
  final notifying = <String, bool>{};

  /// The native code the next writes fail with.
  String? writeFailure;

  @override
  Future<void> writeValue(
    String deviceId,
    String service,
    String characteristic,
    Uint8List value,
    BleOutputProperty bleOutputProperty,
  ) async {
    throw UniversalBleException(
      code: UniversalBleErrorCode.unknownError,
      message: 'Failed to write',
      details: writeFailure,
    );
  }

  @override
  Future<void> startScan({
    ScanFilter? scanFilter,
    PlatformConfig? platformConfig,
  }) async {
    final error = startError;
    if (error != null) {
      startError = null;
      throw error;
    }
    if (!_on()) return;
    starts++;
    scanning = true;
    calls.add('start');
    filters.add(scanFilter?.withServices ?? const []);
    modes.add(platformConfig?.android?.scanMode);
    await startGate?.future;
  }

  @override
  Future<void> stopScan() async {
    if (!_on()) return;
    calls.add('stop');
    await stopGate?.future;
    stops++;
    scanning = false;
    calls.add('stopped');
  }

  @override
  Future<bool> isScanning() async => starts > stops;

  @override
  Future<AvailabilityState> getBluetoothAvailabilityState() async => _state;

  @override
  Future<void> connect(
    String deviceId, {
    Duration? connectionTimeout,
    bool autoConnect = false,
    ConnectionPlatformConfig? platformConfig,
  }) async {
    calls.add('connect');
    await connectGate?.future;
    // CoreBluetooth never answers a connect Bluetooth went away under.
    if (_state != AvailabilityState.poweredOn) return;
    _connected.add(deviceId);
    updateConnection(deviceId, true);
  }

  @override
  Future<int> requestMtu(String deviceId, int expectedMtu) async {
    calls.add('mtu');
    await mtuGate?.future;
    return expectedMtu;
  }

  @override
  Future<BleConnectionState> getConnectionState(String deviceId) async =>
      _connected.contains(deviceId)
      ? BleConnectionState.connected
      : BleConnectionState.disconnected;

  @override
  Future<void> disconnect(String deviceId) async {
    calls.add('disconnect');
    _connected.remove(deviceId);
    updateConnection(deviceId, false);
  }

  @override
  Future<void> setNotifiable(
    String deviceId,
    String service,
    String characteristic,
    BleInputProperty bleInputProperty,
  ) async {
    await notifyGate?.future;
    final on = bleInputProperty != BleInputProperty.disabled;
    calls.add(on ? 'notify on' : 'notify off');
    notifying[characteristic] = on;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

const _device = '00:00:5e:00:53:01';
const _service = '9a5ed1c5-74cc-4c50-b5b6-66a48e7ccff1';
const _characteristic = 'b29e6de3-1aec-48c1-9d05-02cea57ce664';
const _timeout = Duration(seconds: 5);

void main() {
  late _FakePlatform platform;
  late UniversalBleTransport transport;
  late List<TraceEvent> trace;

  setUp(() {
    platform = _FakePlatform();
    UniversalBle.setInstance(platform);
    trace = [];
    transport = UniversalBleTransport(trace: trace.add);
  });

  BleDevice device(String id) => BleDevice(deviceId: id, name: 'GR_$id');

  for (final (platformName, native, attError) in [
    (TargetPlatform.android, '128', 0x80),
    // The stack's own: it could not send the write.
    (TargetPlatform.android, '133', null),
    (TargetPlatform.iOS, '128', 0x80),
    (TargetPlatform.iOS, '133', 0x85),
    (TargetPlatform.iOS, '7', null),
  ]) {
    test('a write that fails with $native on ${platformName.name} is '
        '${attError == null ? 'not ' : ''}an answer of the camera', () async {
      debugDefaultTargetPlatformOverride = platformName;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final link = await transport.connect(_device, timeout: _timeout);
      platform.writeFailure = native;
      await expectLater(
        link.write(_service, _characteristic, Uint8List(1)),
        throwsA(
          isA<BleException>().having((e) => e.attError, 'attError', attError),
        ),
      );
    });
  }

  BleDevice advertising(String id, String service) =>
      BleDevice(deviceId: id, name: 'GR_$id', services: [service]);

  test('a second scan shares the platform scan of the first, and the '
      'platform scan stops with the last of them', () async {
    final seenA = <String>[];
    final seenB = <String>[];
    final subA = transport.scan().listen((a) => seenA.add(a.deviceId));
    await pumpEventQueue();
    final subB = transport.scan().listen((a) => seenB.add(a.deviceId));
    await pumpEventQueue();
    expect(platform.starts, 1);

    platform.updateScanResult(device('a1'));
    await pumpEventQueue();
    expect(seenA, ['a1']);
    expect(seenB, ['a1']);

    await subA.cancel();
    await pumpEventQueue();
    expect(platform.stops, 0, reason: 'scan B still listens');
    platform.updateScanResult(device('a2'));
    await pumpEventQueue();
    expect(seenA, ['a1']);
    expect(seenB, ['a1', 'a2']);

    await subB.cancel();
    await pumpEventQueue();
    expect(platform.stops, 1);
  });

  test('a scan for a service is filtered by the platform at low power '
      'while it is alone, and by the transport next to an unfiltered '
      'scan', () async {
    const other = '0f291746-0c80-4726-87a7-3c501fd3b4b6';
    final watched = <String>[];
    final watch = transport
        .scan(serviceUuids: [_service])
        .listen((a) => watched.add(a.deviceId));
    await pumpEventQueue();
    expect(platform.filters.single, [canonicalUuid(_service)]);
    expect(platform.modes.single, AndroidScanMode.lowPower);

    // A search starts: the platform scan is started again without a
    // filter, at full rate, and the watch still gets only its service.
    final found = <String>[];
    final search = transport.scan().listen((a) => found.add(a.deviceId));
    await pumpEventQueue();
    expect(platform.calls, ['start', 'stop', 'stopped', 'start']);
    expect(platform.filters.last, isEmpty);
    expect(platform.modes.last, AndroidScanMode.lowLatency);
    platform
      ..updateScanResult(advertising('on', _service))
      ..updateScanResult(advertising('off', other));
    await pumpEventQueue();
    expect(found, ['on', 'off']);
    expect(watched, ['on']);

    // The search ends: the watch is alone again, filtered by the platform.
    await search.cancel();
    await pumpEventQueue();
    expect(platform.filters.last, [canonicalUuid(_service)]);
    expect(platform.modes.last, AndroidScanMode.lowPower);
    expect(await platform.isScanning(), isTrue);

    await watch.cancel();
    await pumpEventQueue();
    expect(await platform.isScanning(), isFalse);
  });

  test('a watch says how much of the time the platform listens, and one '
      'started in its place changes that in a single restart', () async {
    final fast = transport
        .scan(serviceUuids: [_service], rate: BleScanRate.full)
        .listen((_) {});
    await pumpEventQueue();
    expect(platform.filters.single, [canonicalUuid(_service)]);
    expect(platform.modes.single, AndroidScanMode.lowLatency);

    final steady = transport
        .scan(serviceUuids: [_service], rate: BleScanRate.balanced)
        .listen((_) {});
    unawaited(fast.cancel());
    await pumpEventQueue();
    expect(platform.calls, ['start', 'stop', 'stopped', 'start']);
    expect(platform.filters.last, [canonicalUuid(_service)]);
    expect(platform.modes.last, AndroidScanMode.balanced);

    // Next to a watch at low power, the platform listens for the one that
    // asks for more.
    final slow = transport.scan(serviceUuids: [_service]).listen((_) {});
    await pumpEventQueue();
    expect(platform.starts, 2);
    await steady.cancel();
    await pumpEventQueue();
    expect(platform.modes.last, AndroidScanMode.lowPower);
    await slow.cancel();
  });

  test('a watch replaced by one that asks for the same leaves the platform '
      'scan running; one started after the first has ended starts it anew, '
      'as a platform that reports a camera once per scan needs', () async {
    Stream<BleAdvertisement> watch() =>
        transport.scan(serviceUuids: [_service], rate: BleScanRate.full);
    final first = watch().listen((_) {});
    await pumpEventQueue();
    expect(platform.calls, ['start']);

    final second = watch().listen((_) {});
    unawaited(first.cancel());
    await pumpEventQueue();
    expect(platform.calls, ['start']);

    await second.cancel();
    final third = watch().listen((_) {});
    await pumpEventQueue();
    expect(platform.calls, ['start', 'stop', 'stopped', 'start']);
    await third.cancel();
  });

  test('a scan the platform refuses to start ends with its error, and the '
      'next one starts', () async {
    platform.startError = StateError('Bluetooth is off');
    final errors = <Object>[];
    final done = Completer<void>();
    transport.scan().listen((_) {}, onError: errors.add, onDone: done.complete);
    await done.future;
    expect(errors.single, isA<StateError>());
    expect(platform.starts, 0);

    final sub = transport.scan().listen((_) {});
    await pumpEventQueue();
    expect(platform.starts, 1);
    await sub.cancel();
  });

  test('a new scan can start after the previous one is cancelled', () async {
    final subA = transport.scan().listen((_) {});
    await pumpEventQueue();
    await subA.cancel();
    await pumpEventQueue();

    final errorsB = <Object>[];
    final subB = transport.scan().listen((_) {}, onError: errorsB.add);
    await pumpEventQueue();
    expect(errorsB, isEmpty);
    expect(platform.starts, 2);

    await transport.close();
    await pumpEventQueue();
    expect(platform.stops, 2);
    await subB.cancel();
    await pumpEventQueue();
    expect(platform.stops, 2, reason: 'close already stopped scan B');
  });

  test('a scan requested while the previous one is stopping starts after '
      'the stop', () async {
    final subA = transport.scan().listen((_) {});
    await pumpEventQueue();
    platform.stopGate = Completer();

    // As when the Cameras screen stops its nearby scan and a connection
    // starts its own a moment later.
    unawaited(subA.cancel());
    await pumpEventQueue();
    final errorsB = <Object>[];
    final subB = transport.scan().listen((_) {}, onError: errorsB.add);
    await pumpEventQueue();
    expect(platform.calls, ['start', 'stop'], reason: 'B waits for A');

    platform.stopGate!.complete();
    await pumpEventQueue();
    expect(errorsB, isEmpty);
    expect(platform.calls, ['start', 'stop', 'stopped', 'start']);
    expect(await platform.isScanning(), isTrue);

    await subB.cancel();
  });

  test('a scan requested as the previous one is cancelled takes over the '
      'platform scan without a stop', () async {
    final subA = transport.scan().listen((_) {});
    await pumpEventQueue();
    unawaited(subA.cancel());
    final seenB = <String>[];
    final subB = transport.scan().listen((a) => seenB.add(a.deviceId));
    await pumpEventQueue();
    expect(platform.calls, ['start']);
    platform.updateScanResult(device('b1'));
    await pumpEventQueue();
    expect(seenB, ['b1']);
    await subB.cancel();
    await pumpEventQueue();
    expect(platform.calls, ['start', 'stop', 'stopped']);
  });

  group('a connect still running when another owner connects', () {
    // As when a pairing run is cancelled while connecting and the session
    // to the previous camera, or the next run, connects straight away: the
    // cancelled run drops its link once its connect returns.
    Future<void> expectEarlierOwnerCannotDrop(
      Future<BleConnection> first,
      Future<BleConnection> second,
    ) async {
      final earlier = await first;
      final newer = await second;
      var newerDropped = false;
      unawaited(newer.disconnected.then((_) => newerDropped = true));

      await earlier.disconnect();
      await pumpEventQueue();
      expect(platform.calls, isNot(contains('disconnect')));
      expect(newerDropped, isFalse);
      expect((await earlier.disconnected).requested, isTrue);
      await expectLater(earlier.discover(), throwsA(isA<BleException>()));

      await newer.disconnect();
      expect(platform.calls.where((c) => c == 'disconnect'), hasLength(1));
      expect((await newer.disconnected).requested, isTrue);
    }

    test('waits for the native connect, and the earlier owner cannot drop '
        'the newer one', () async {
      platform.connectGate = Completer();
      final first = transport.connect(_device, timeout: _timeout);
      await pumpEventQueue();
      final second = transport.connect(_device, timeout: _timeout);
      await pumpEventQueue();
      expect(platform.calls, ['connect'], reason: 'one native connect');

      platform.connectGate!.complete();
      await expectEarlierOwnerCannotDrop(first, second);
      expect(platform.calls.where((c) => c == 'connect'), hasLength(1));
    });

    test('waits for the MTU request, and the earlier owner cannot drop the '
        'newer one', () async {
      platform.mtuGate = Completer();
      final first = transport.connect(_device, timeout: _timeout);
      await pumpEventQueue();
      expect(platform.calls, ['connect', 'mtu']);
      var secondDone = false;
      final second = transport.connect(_device, timeout: _timeout)
        ..then((_) => secondDone = true, onError: (Object _) {}).ignore();
      await pumpEventQueue();
      expect(secondDone, isFalse, reason: 'the link is still being set up');

      platform.mtuGate!.complete();
      await expectEarlierOwnerCannotDrop(first, second);
    });
  });

  test(
    'a connect after the newest owner disconnected opens a new link',
    () async {
      final first = await transport.connect(_device, timeout: _timeout);
      await first.disconnect();
      await transport.connect(_device, timeout: _timeout);
      expect(platform.calls, [
        'connect',
        'mtu',
        'disconnect',
        'connect',
        'mtu',
      ]);
    },
  );

  test('a watcher replaced right after it was cancelled keeps the '
      "camera's notifications on", () async {
    final connection = await transport.connect(_device, timeout: _timeout);
    final old = connection.subscribe(_service, _characteristic).listen((_) {});
    await pumpEventQueue();
    expect(platform.notifying.values.single, isTrue);

    // As CameraRemote does when watching goes off and on quickly: the old
    // stream's cancel is not awaited before the new one listens.
    platform.notifyGate = Completer();
    unawaited(old.cancel());
    final values = <Uint8List>[];
    final replacement = connection
        .subscribe(_service, _characteristic)
        .listen(values.add);
    await pumpEventQueue();
    platform.notifyGate!.complete();
    await pumpEventQueue();
    expect(platform.notifying.values.single, isTrue);

    platform.updateCharacteristicValue(
      _device,
      _characteristic,
      Uint8List.fromList([1]),
      null,
    );
    await pumpEventQueue();
    expect(values, hasLength(1));

    await replacement.cancel();
    await pumpEventQueue();
    expect(platform.notifying.values.single, isFalse, reason: 'nobody left');
  });

  group('when Bluetooth goes away and comes back', () {
    /// Both kinds of restart: Bluetooth turned off and on, which Android
    /// reports with a state in between, and `bluetoothd` restarting.
    const restarts = {
      'turned off and on': [
        AvailabilityState.resetting,
        AvailabilityState.poweredOff,
        AvailabilityState.resetting,
      ],
      'restarted': [AvailabilityState.resetting, AvailabilityState.unknown],
    };

    Future<void> report(AvailabilityState state) async {
      platform.report(state);
      await pumpEventQueue();
    }

    for (final MapEntry(key: how, value: states) in restarts.entries) {
      test('$how, every listener hears cameras again from one scan, each '
          'time', () async {
        final all = <String>[];
        final watched = <String>[];
        final errors = <Object>[];
        final search = transport.scan().listen(
          (a) => all.add(a.deviceId),
          onError: errors.add,
        );
        final watch = transport
            .scan(serviceUuids: [_service])
            .listen((a) => watched.add(a.deviceId), onError: errors.add);
        await pumpEventQueue();
        final startsBefore = platform.starts;

        for (final round in [1, 2]) {
          for (final state in states) {
            await report(state);
          }
          await report(AvailabilityState.poweredOn);
          expect(platform.starts, startsBefore + round);
          platform
            ..advertise(advertising('camera$round', _service))
            ..advertise(device('other$round'));
          await pumpEventQueue();
        }
        expect(all, ['camera1', 'other1', 'camera2', 'other2']);
        expect(watched, ['camera1', 'camera2']);
        expect(errors, isEmpty);

        await search.cancel();
        await watch.cancel();
        expect(platform.scanning, isFalse);
      });
    }

    test('changes the app slept through, all reported as the state they '
        'ended in, still start the scan again', () async {
      final seen = <String>[];
      final sub = transport.scan().listen((a) => seen.add(a.deviceId));
      await pumpEventQueue();
      platform.scanning = false;
      await report(AvailabilityState.poweredOn);
      platform.advertise(device('a1'));
      await pumpEventQueue();
      expect(seen, ['a1']);
      await sub.cancel();
    });

    test('a change the app slept through ends the links from before it, '
        'and the next connect opens a new one', () async {
      final sub = transport.scan().listen((_) {});
      final first = await transport.connect(_device, timeout: _timeout);
      var dropped = false;
      unawaited(first.disconnected.then((_) => dropped = true));
      await report(AvailabilityState.poweredOn);
      expect(dropped, isTrue);

      final second = await transport.connect(_device, timeout: _timeout);
      expect(platform.calls.where((c) => c == 'connect'), hasLength(2));
      dropped = false;
      unawaited(second.disconnected.then((_) => dropped = true));
      await pumpEventQueue();
      expect(dropped, isFalse);
      await sub.cancel();
    });

    test('CoreBluetooth reporting twice that it is on as it starts leaves a '
        'connect under way alone', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      platform.connectGate = Completer();
      final connecting = transport.connect(_device, timeout: _timeout);
      await pumpEventQueue();
      await report(AvailabilityState.poweredOn);
      platform.connectGate!.complete();
      expect((await connecting).deviceId, _device);
    });

    test('a scan cancelled meanwhile does not come back', () async {
      final sub = transport.scan().listen((_) {});
      await pumpEventQueue();
      await report(AvailabilityState.poweredOff);
      await sub.cancel();
      await report(AvailabilityState.poweredOn);
      expect(platform.starts, 1);
      expect(platform.scanning, isFalse);
    });

    test('a scan cancelled as it starts again is stopped', () async {
      final sub = transport.scan().listen((_) {});
      await pumpEventQueue();
      await report(AvailabilityState.poweredOff);
      platform.startGate = Completer();
      await report(AvailabilityState.poweredOn);
      expect(platform.starts, 2);
      final cancelled = sub.cancel();
      platform.startGate!.complete();
      await cancelled;
      expect(platform.scanning, isFalse);
    });

    test('a scan asked for during a restart waits for its end', () async {
      final running = transport.scan().listen((_) {});
      await pumpEventQueue();
      await report(AvailabilityState.resetting);
      final seen = <String>[];
      final errors = <Object>[];
      final late = transport.scan().listen(
        (a) => seen.add(a.deviceId),
        onError: errors.add,
      );
      await pumpEventQueue();
      await report(AvailabilityState.poweredOn);
      platform.advertise(device('a1'));
      await pumpEventQueue();
      expect(seen, ['a1']);
      expect(errors, isEmpty);
      expect(platform.starts, 2);
      await late.cancel();
      await running.cancel();
    });

    test('a scan asked for while Bluetooth is off fails as the platform '
        'says, and the one that waits goes on', () async {
      final seen = <String>[];
      final errors = <Object>[];
      final waiting = transport.scan().listen(
        (a) => seen.add(a.deviceId),
        onError: errors.add,
      );
      await pumpEventQueue();
      await report(AvailabilityState.poweredOff);

      await expectLater(
        transport.scan(serviceUuids: [_service]),
        emitsInOrder([
          emitsError(
            isA<BleException>().having(
              (e) => e.code,
              'code',
              BleErrorCode.poweredOff,
            ),
          ),
          emitsDone,
        ]),
      );
      await report(AvailabilityState.poweredOn);
      platform.advertise(device('a1'));
      await pumpEventQueue();
      expect(errors, isEmpty);
      expect(seen, ['a1']);
      await waiting.cancel();
    });

    test('a scan the platform ignored while Bluetooth was off starts with '
        'it', () async {
      platform
        ..refusesWhileOff = false
        ..report(AvailabilityState.poweredOff);
      final seen = <String>[];
      final sub = transport.scan().listen((a) => seen.add(a.deviceId));
      await pumpEventQueue();
      expect(platform.scanning, isFalse);
      await report(AvailabilityState.poweredOn);
      platform.advertise(device('a1'));
      await pumpEventQueue();
      expect(seen, ['a1']);
      await sub.cancel();
    });

    test('a link the platform never reported down ends, and the next '
        'connect opens a new one', () async {
      final first = await transport.connect(_device, timeout: _timeout);
      await report(AvailabilityState.poweredOff);
      expect((await first.disconnected).requested, isFalse);
      await expectLater(
        transport.connect(_device, timeout: _timeout),
        throwsA(
          isA<BleException>().having(
            (e) => e.code,
            'code',
            BleErrorCode.poweredOff,
          ),
        ),
      );

      await report(AvailabilityState.poweredOn);
      final second = await transport.connect(_device, timeout: _timeout);
      expect(platform.calls.where((c) => c == 'connect'), hasLength(2));
      var dropped = false;
      unawaited(second.disconnected.then((_) => dropped = true));
      await pumpEventQueue();
      expect(dropped, isFalse);
    });

    test('a connect under way fails at once instead of holding up the next '
        'one until its timeout', () async {
      platform.connectGate = Completer();
      Object? error;
      unawaited(
        transport
            .connect(_device, timeout: _timeout)
            .then((_) {}, onError: (Object e) => error = e),
      );
      await pumpEventQueue();
      await report(AvailabilityState.poweredOff);
      expect(error, isA<BleException>());

      platform.connectGate = null;
      await report(AvailabilityState.poweredOn);
      final second = await transport.connect(_device, timeout: _timeout);
      expect(second.deviceId, _device);
    });

    test('CoreBluetooth forgets its devices in a reset, so a connect waits '
        'until the camera advertises again', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final first = await transport.connect(_device, timeout: _timeout);
      await report(AvailabilityState.resetting);
      await first.disconnected;
      await report(AvailabilityState.poweredOn);

      platform.calls.clear();
      final second = transport.connect(_device, timeout: _timeout);
      await pumpEventQueue();
      expect(platform.calls, ['start']);
      platform
        ..advertise(device('00:00:5e:00:53:02'))
        ..advertise(device(_device));
      expect((await second).deviceId, _device);
      expect(platform.scanning, isFalse);
      expect(
        [
          for (final e in trace)
            if (e.kind == 'transport.scan.advertisement') e.fields['deviceId'],
        ],
        ['00:00:5e:00:53:02', _device],
      );

      // Heard once, it is known until the next reset.
      await (await second).disconnect();
      platform.calls.clear();
      await transport.connect(_device, timeout: _timeout);
      expect(platform.calls, isNot(contains('start')));
    });

    test('the trace says what the adapter did, which link that ended and '
        'when the scan went on', () async {
      final sub = transport.scan().listen((_) {});
      await transport.connect(_device, timeout: _timeout);
      await pumpEventQueue();
      trace.clear();
      await report(AvailabilityState.poweredOff);
      await report(AvailabilityState.poweredOn);
      expect(
        [for (final e in trace) (e.kind, e.fields['state'])],
        [
          ('transport.adapter', 'poweredOff'),
          ('transport.link.lost', null),
          ('transport.adapter', 'poweredOn'),
          ('transport.platformScan.stop', null),
          ('transport.platformScan.start', null),
        ],
      );
      await sub.cancel();
    });
  });
}
