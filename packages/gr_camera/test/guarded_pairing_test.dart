import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:gr_camera/src/environment.dart' show EnvironmentInternals;
import 'package:gr_fake_camera/gr_fake_camera.dart';
import 'package:gr_protocol/gr_protocol.dart'
    show
        BleAdvertisement,
        BleConnection,
        BleScanRate,
        BleTransport,
        PairingSetting,
        PairingSettingRecord;

/// [GuardedPairingRun] and [LeftoverPairingSetting] against a simulated
/// camera and Mac.
void main() {
  late FakeGrCamera camera;
  late GrCameraEnvironment environment;
  late NearbyCamera target;
  late List<TraceEvent> trace;
  late List<GuardedPairingStage> stages;

  void setUpCamera({
    bool leftOn = false,
    bool pairs = true,
    Duration approvalDelay = Duration.zero,
    Duration bluetoothRestart = const Duration(milliseconds: 150),
  }) {
    camera = FakeGrCamera(
      config: FakeCameraConfig(
        executePairingOpen: true,
        autoConfirmPairing: pairs ? Duration.zero : null,
        pairingSettingLeftOn: leftOn,
        approvalDelay: approvalDelay,
        bluetoothRestart: bluetoothRestart,
        advertisingInterval: const Duration(milliseconds: 5),
        connectDelay: Duration.zero,
        bleLatency: Duration.zero,
      ),
      media: syntheticMedia(),
    );
    addTearDown(camera.close);
    trace = [];
    stages = [];
    environment = GrCameraEnvironment(
      ble: camera.transport,
      wifi: camera.wifi,
      pairingSetting: camera.pairingSetting,
      trace: trace.add,
    );
    target = NearbyCamera(
      deviceId: camera.config.deviceId,
      model: GrModel.gr4,
      serial: camera.config.serial,
      bluetoothName: camera.config.bluetoothName,
      powerOn: true,
    );
  }

  GuardedPairingRun newRun({
    void Function(GuardedPairingStage stage)? onStage,
  }) => GuardedPairingRun(
    environment,
    target: target,
    clientName: 'GR Photo',
    onStage: (stage) {
      stages.add(stage);
      onStage?.call(stage);
    },
  );

  LeftoverPairingSetting leftover() => LeftoverPairingSetting(environment);

  Matcher failsWith(
    GuardedPairingFailure failure, {
    bool settingLeftOn = false,
    bool paired = false,
  }) => throwsA(
    isA<GuardedPairingException>().having(
      (e) => (e.failure, e.settingLeftOn, e.paired != null),
      '(failure, setting left on, paired)',
      (failure, settingLeftOn, paired),
    ),
  );

  void expectSettingAsBefore({int? value}) {
    expect(
      (
        camera.pairingSettingValue,
        camera.pairingSettingRecord,
        camera.holdsPairingSetting,
      ),
      (value, null, false),
    );
  }

  Future<void> until(bool Function() condition, String what) async {
    final watch = Stopwatch()..start();
    while (!condition()) {
      if (watch.elapsed > const Duration(seconds: 10)) fail('no $what');
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
  }

  int count(String kind) => trace.where((e) => e.kind == kind).length;

  test('pairs with the setting on, puts it back and only then proves the '
      'pairing with one reconnect', () async {
    setUpCamera();
    final log = <Object>[];
    void note(Object what) => log.add((what, camera.pairingSettingValue));
    final run = newRun(onStage: note);
    await run.prepare();
    final paired = await run.pair(onPairingStage: note);

    expect(paired.serialNumber, '1234567');
    expect(camera.registeredClientName, 'GR Photo');
    expect(log, [
      (GuardedPairingStage.approval, null),
      (GuardedPairingStage.turningOn, 1),
      (GuardedPairingStage.waitingForBluetooth, 1),
      (GuardedPairingStage.ready, 1),
      (GuardedPairingStage.pairing, 1),
      (GrPairingStage.scanning, 1),
      (GrPairingStage.awaitingConfirmation, 1),
      (GrPairingStage.registering, 1),
      (GuardedPairingStage.restoring, 1),
      (GuardedPairingStage.proving, null),
      (GuardedPairingStage.done, null),
    ]);
    expectSettingAsBefore();
    expect(count('transport.connect'), 2);
    expect(camera.linkCount, 0);
  });

  test(
    'notes that the setting is its own before the setting goes on',
    () async {
      setUpCamera(approvalDelay: const Duration(milliseconds: 50));
      camera.pairingSettingValue = 3;
      final run = newRun();
      final preparing = run.prepare();
      await until(() => camera.pairingSettingRecord != null, 'note');
      expect(camera.pairingSettingValue, 3);
      expect(
        camera.pairingSettingRecord,
        const PairingSettingRecord(previous: 3),
      );
      await preparing;
      expect(camera.pairingSettingValue, PairingSetting.on);
      await run.cancel();
      expectSettingAsBefore(value: 3);
    },
  );

  test('every call and its outcome reaches the trace', () async {
    setUpCamera();
    final run = newRun();
    await run.prepare();
    await run.pair();
    final kinds = [
      for (final e in trace)
        if (e.kind.startsWith('pairingSetting.')) e.kind.split('.')[1],
    ];
    expect(kinds.toSet(), {
      'isHeld',
      'value',
      'setRecord',
      'turnOn',
      'inEffect',
      'release',
      'ended',
    });
    expect(count('pair.guarded.stage'), stages.length);
  });

  group('nothing is paired and the setting is as before when', () {
    test('the approval is declined', () async {
      setUpCamera();
      camera.pairingSettingOutcome = FakePairingSettingOutcome.decline;
      final run = newRun();
      await expectLater(
        run.prepare(),
        failsWith(GuardedPairingFailure.approvalDeclined),
      );
      expect(stages, [GuardedPairingStage.approval]);
      expectSettingAsBefore();
      expect(run.pair, throwsStateError);
      await run.cancel();
    });

    test('Bluetooth is off, without asking for approval', () async {
      setUpCamera();
      camera.adapterState = BleAdapterState.poweredOff;
      await expectLater(
        newRun().prepare(),
        failsWith(GuardedPairingFailure.bluetoothNotOn),
      );
      expect(count('pairingSetting.turnOn'), 0);
      expectSettingAsBefore();
    });

    test('Bluetooth does not run with the setting', () async {
      setUpCamera();
      camera.pairingSettingOutcome = FakePairingSettingOutcome.notInEffect;
      await expectLater(
        newRun().prepare(),
        failsWith(GuardedPairingFailure.overrideNotInEffect),
      );
      expect(stages, isNot(contains(GuardedPairingStage.ready)));
      expectSettingAsBefore();
    });

    testWidgets('Bluetooth does not come back', (tester) async {
      setUpCamera();
      camera.pairingSettingOutcome =
          FakePairingSettingOutcome.bluetoothStaysOff;
      Object? error;
      newRun().prepare().onError((e, _) => error = e).ignore();
      for (var i = 0; i < 300 && error == null; i++) {
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(
        error,
        isA<GuardedPairingException>().having(
          (e) => (e.failure, e.settingLeftOn),
          'failure',
          (GuardedPairingFailure.bluetoothNotOn, false),
        ),
      );
      expectSettingAsBefore();
      await tester.runAsync(camera.close);
    });

    test('the camera refuses', () async {
      setUpCamera();
      final run = newRun();
      await run.prepare();
      camera.executePairingOpen = false;
      await expectLater(
        run.pair(),
        failsWith(GuardedPairingFailure.pairingFailed),
      );
      expect(stages.last, GuardedPairingStage.restoring);
      expectSettingAsBefore();
    });

    test('the run is cancelled while the user is asked', () async {
      setUpCamera(approvalDelay: const Duration(milliseconds: 50));
      final run = newRun();
      final preparing = expectLater(
        run.prepare(),
        failsWith(GuardedPairingFailure.cancelled),
      );
      await until(() => count('pairingSetting.turnOn') == 1, 'question');
      await run.cancel();
      expectSettingAsBefore();
      await preparing;
    });

    test('the run is cancelled while Bluetooth restarts', () async {
      setUpCamera(bluetoothRestart: const Duration(seconds: 1));
      final run = newRun();
      final preparing = expectLater(
        run.prepare(),
        failsWith(GuardedPairingFailure.cancelled),
      );
      await until(() => run.stage == GuardedPairingStage.turningOn, 'restart');
      await run.cancel();
      expectSettingAsBefore();
      await preparing;
    });

    test('the run is cancelled before Pair', () async {
      setUpCamera();
      final run = newRun();
      await run.prepare();
      await run.cancel();
      expectSettingAsBefore();
      await expectLater(run.pair(), failsWith(GuardedPairingFailure.cancelled));
      expect(count('pair.bond.start'), 0);
    });

    test('the run is cancelled while the camera waits for OK', () async {
      setUpCamera(pairs: false);
      final run = newRun();
      await run.prepare();
      final pairing = expectLater(
        run.pair(),
        failsWith(GuardedPairingFailure.cancelled),
      );
      await until(() => camera.pairingPending, 'bond');
      await run.cancel();
      expectSettingAsBefore();
      await pairing;
      expect(camera.bonded, isFalse);
    });
  });

  group('the setting going off by itself', () {
    test('ends a run that waits for Pair, which then pairs nothing', () async {
      setUpCamera();
      final run = newRun();
      await run.prepare();
      camera.endPairingSettingHold(restores: true);
      final why = await run.expired;
      expect(
        (why.failure, why.settingLeftOn),
        (GuardedPairingFailure.overrideEnded, false),
      );
      expectSettingAsBefore();
      await expectLater(
        run.pair(),
        failsWith(GuardedPairingFailure.overrideEnded),
      );
      expect(count('pair.scan'), 0);
    });

    test(
      'while Bluetooth comes back ends the run as soon as it is ready',
      () async {
        setUpCamera();
        final run = newRun(
          onStage: (stage) {
            if (stage == GuardedPairingStage.waitingForBluetooth) {
              camera.endPairingSettingHold(restores: true);
            }
          },
        );
        await run.prepare();
        expect(
          (await run.expired).failure,
          GuardedPairingFailure.overrideEnded,
        );
        await expectLater(
          run.pair(),
          failsWith(GuardedPairingFailure.overrideEnded),
        );
        expect(count('pair.scan'), 0);
        expectSettingAsBefore();
      },
    );

    test('stops a pairing that waits for OK', () async {
      setUpCamera(pairs: false);
      final run = newRun();
      await run.prepare();
      final pairing = expectLater(
        run.pair(),
        failsWith(GuardedPairingFailure.overrideEnded),
      );
      await until(() => camera.pairingPending, 'bond');
      camera.endPairingSettingHold(restores: true);
      await pairing;
      expect(camera.bonded, isFalse);
      expectSettingAsBefore();
    });

    test('stops a pairing that has not reached the camera yet, which would '
        'pair without the setting', () async {
      setUpCamera();
      final run = newRun();
      await run.prepare();
      camera.inRange = false;
      final pairing = expectLater(
        run.pair(),
        failsWith(GuardedPairingFailure.overrideEnded),
      );
      await until(() => count('pair.scan') == 1, 'scan');
      camera
        ..endPairingSettingHold(restores: true)
        ..inRange = true;
      await pairing;
      expect(count('pair.bond.start'), 0);
      expect(camera.bonded, isFalse);
    });

    test('is told apart from being killed, which leaves the setting on and '
        'its note in place', () async {
      setUpCamera();
      final run = newRun();
      await run.prepare();
      camera.endPairingSettingHold(restores: false);
      expect((await run.expired).settingLeftOn, isTrue);
      expect(camera.pairingSettingValue, PairingSetting.on);
      expect(
        camera.pairingSettingRecord,
        const PairingSettingRecord(previous: null),
      );
      await leftover().remove();
      expectSettingAsBefore();
    });
  });

  group('after the camera was paired', () {
    test('a setting that stays on is a failure with the camera, and no '
        'reconnect is tried', () async {
      setUpCamera();
      final run = newRun();
      await run.prepare();
      camera.pairingSettingOutcome = FakePairingSettingOutcome.notRestored;
      await expectLater(
        run.pair(),
        failsWith(
          GuardedPairingFailure.restoreFailed,
          settingLeftOn: true,
          paired: true,
        ),
      );
      expect(camera.pairingSettingRecord, isNotNull);
      expect(count('transport.connect'), 1);
    });

    for (final (what, lose) in <(String, void Function())>[
      ('has forgotten the pairing', () => camera.forgetPairing()),
      ('is out of reach', () => camera.inRange = false),
    ]) {
      test('a camera that $what fails the proof after one try', () async {
        setUpCamera();
        final run = newRun(
          onStage: (stage) {
            if (stage == GuardedPairingStage.proving) lose();
          },
        );
        await run.prepare();
        await expectLater(
          run.pair(),
          failsWith(GuardedPairingFailure.proofFailed, paired: true),
        );
        expectSettingAsBefore();
        expect(count('transport.connect'), 2);
        expect(camera.linkCount, 0);
      });
    }

    test('a proof that reaches another camera is none', () async {
      setUpCamera();
      final other = FakeGrCamera(
        config: const FakeCameraConfig(
          serial: '7654321',
          bonded: true,
          connectDelay: Duration.zero,
          bleLatency: Duration.zero,
        ),
        media: syntheticMedia(),
      );
      addTearDown(other.close);
      final transport = _SwitchedTransport(camera.transport);
      environment = GrCameraEnvironment(
        ble: transport,
        wifi: camera.wifi,
        pairingSetting: camera.pairingSetting,
        trace: trace.add,
      );
      final run = newRun(
        onStage: (stage) {
          if (stage == GuardedPairingStage.proving) {
            transport.current = other.transport;
          }
        },
      );
      await run.prepare();
      await expectLater(
        run.pair(),
        failsWith(GuardedPairingFailure.proofFailed, paired: true),
      );
      expect(count('transport.connect'), 2);
      expectSettingAsBefore();
    });

    test('a cancel still puts the setting back and keeps the camera', () async {
      setUpCamera(bluetoothRestart: const Duration(milliseconds: 300));
      late final GuardedPairingRun run;
      run = newRun(
        onStage: (stage) {
          if (stage == GuardedPairingStage.restoring) {
            unawaited(run.cancel());
          }
        },
      );
      await run.prepare();
      await expectLater(
        run.pair(),
        failsWith(GuardedPairingFailure.cancelled, paired: true),
      );
      expectSettingAsBefore();
      expect(stages, isNot(contains(GuardedPairingStage.proving)));
    });
  });

  group('a setting left on', () {
    test('by an earlier run is found and removed after approval', () async {
      setUpCamera(leftOn: true);
      final setting = leftover();
      expect(await setting.exists(), isTrue);

      camera.pairingSettingOutcome = FakePairingSettingOutcome.decline;
      await expectLater(
        setting.remove(),
        failsWith(GuardedPairingFailure.approvalDeclined, settingLeftOn: true),
      );
      expect(await setting.exists(), isTrue);

      camera.pairingSettingOutcome = FakePairingSettingOutcome.allow;
      await setting.remove();
      expectSettingAsBefore();
      expect(await setting.exists(), isFalse);
    });

    test('goes back to the value it had', () async {
      setUpCamera();
      camera
        ..pairingSettingValue = PairingSetting.on
        ..pairingSettingRecord = const PairingSettingRecord(previous: 3);
      await leftover().remove();
      expectSettingAsBefore(value: 3);
    });

    test('that could not be removed is still there', () async {
      setUpCamera(leftOn: true);
      camera.pairingSettingOutcome = FakePairingSettingOutcome.notRestored;
      final setting = leftover();
      await expectLater(
        setting.remove(),
        failsWith(GuardedPairingFailure.restoreFailed, settingLeftOn: true),
      );
      expect(await setting.exists(), isTrue);
    });

    test('by someone else is no leftover, and survives a pairing', () async {
      setUpCamera();
      camera.pairingSettingValue = PairingSetting.on;
      final setting = leftover();
      expect(await setting.exists(), isFalse);
      await setting.remove();
      expect(count('pairingSetting.putBack'), 0);

      final run = newRun();
      await run.prepare();
      expect(camera.pairingSettingRecord, isNull);
      await run.pair();
      expectSettingAsBefore(value: PairingSetting.on);
    });

    test('that went off after the app had gone leaves only a note, which is '
        'dropped', () async {
      setUpCamera();
      camera.pairingSettingRecord = const PairingSettingRecord(previous: null);
      expect(await leftover().exists(), isFalse);
      expect(camera.pairingSettingRecord, isNull);
      // Turned on by someone else later: not GR Photo's.
      camera.pairingSettingValue = PairingSetting.on;
      expect(await leftover().exists(), isFalse);
    });

    test('by another copy of the app that still runs is no leftover, and its '
        'note stays', () async {
      setUpCamera(approvalDelay: const Duration(milliseconds: 50));
      final other = newRun();
      await other.prepare();
      expect(await leftover().exists(), isFalse);
      await leftover().remove();
      expect(count('pairingSetting.putBack'), 0);
      expect(camera.pairingSettingRecord, isNotNull);
      camera.endPairingSettingHold(restores: false);
      expect(await leftover().exists(), isTrue);
    });

    test('is put back by the next pairing without a second approval', () async {
      setUpCamera(leftOn: true);
      final run = newRun();
      await run.prepare();
      await run.pair();
      expectSettingAsBefore();
      expect(count('pairingSetting.turnOn'), 1);
      expect(count('pairingSetting.putBack'), 0);
    });

    test('stays noted when that pairing is declined', () async {
      setUpCamera(leftOn: true);
      camera.pairingSettingOutcome = FakePairingSettingOutcome.decline;
      await expectLater(
        newRun().prepare(),
        failsWith(GuardedPairingFailure.approvalDeclined, settingLeftOn: true),
      );
      expect(await leftover().exists(), isTrue);
    });
  });

  group('while another copy of the app holds the setting', () {
    test('no pairing starts, and nothing is asked', () async {
      setUpCamera();
      final other = newRun();
      await other.prepare();
      await expectLater(
        newRun().prepare(),
        failsWith(GuardedPairingFailure.settingInUse),
      );
      expect(count('pairingSetting.turnOn'), 1);
      expect(camera.pairingSettingRecord, isNotNull);
      expect(other.stage, GuardedPairingStage.ready);
      await other.pair();
      expectSettingAsBefore();
    });

    test('a run that was asking already ends, and keeps the note', () async {
      setUpCamera(approvalDelay: const Duration(milliseconds: 50));
      final run = newRun();
      final preparing = expectLater(
        run.prepare(),
        failsWith(GuardedPairingFailure.settingInUse),
      );
      await until(() => count('pairingSetting.turnOn') == 1, 'question');
      camera.pairingSettingOutcome = FakePairingSettingOutcome.inUse;
      await preparing;
      await run.cancel();
      expect(camera.pairingSettingRecord, isNotNull);
    });

    test('a prompt that is still declined keeps its note', () async {
      setUpCamera(approvalDelay: const Duration(milliseconds: 100));
      final other = newRun();
      final preparing = other.prepare();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final declined = expectLater(
        newRun().prepare(),
        failsWith(GuardedPairingFailure.approvalDeclined),
      );
      await until(() => camera.holdsPairingSetting, 'hold');
      camera.pairingSettingOutcome = FakePairingSettingOutcome.decline;
      await declined;
      expect(camera.pairingSettingRecord, isNotNull);
      await preparing;
      await other.cancel();
      expectSettingAsBefore();
    });
  });

  test('a note that another copy dropped during the prompt is there once the '
      'setting is on', () async {
    setUpCamera(approvalDelay: const Duration(milliseconds: 50));
    final run = newRun();
    final preparing = run.prepare();
    await until(() => count('pairingSetting.turnOn') == 1, 'question');
    expect(await leftover().exists(), isFalse);
    expect(camera.pairingSettingRecord, isNull);
    await preparing;
    expect(camera.pairingSettingRecord, isNotNull);
    await run.cancel();
    expectSettingAsBefore();
  });

  test('without a setting there is no guarded run and no leftover', () async {
    setUpCamera();
    environment = GrCameraEnvironment(
      ble: camera.transport,
      wifi: camera.wifi,
      trace: trace.add,
    );
    expect(environment.pairsWithSetting, isFalse);
    expect(environment.pairingSetting, isNull);
    expect(newRun, throwsStateError);
    expect(await leftover().exists(), isFalse);
  });

  test('a camera that was just refused waits out its interval, whatever '
      'device id it has after the restart', () async {
    setUpCamera();
    final run = newRun();
    await run.prepare();
    camera.executePairingOpen = false;
    await expectLater(run.pair(), throwsA(isA<GuardedPairingException>()));
    final again = NearbyCamera(
      deviceId: 'another-id',
      model: target.model,
      serial: target.serial,
      bluetoothName: target.bluetoothName,
      powerOn: true,
    );
    expect(PairingRun.nextAttemptAt(environment, again), isNotNull);
  });
}

/// Reaches whichever camera is [current].
final class _SwitchedTransport implements BleTransport {
  new(this.current);

  BleTransport current;

  @override
  Future<BleAdapterState> adapterState() => current.adapterState();

  @override
  Stream<BleAdvertisement> scan({
    List<String> serviceUuids = const [],
    BleScanRate? rate,
  }) => current.scan(serviceUuids: serviceUuids, rate: rate);

  @override
  Future<BleConnection> connect(String deviceId, {required Duration timeout}) =>
      current.connect(deviceId, timeout: timeout);

  @override
  Future<void> close() => current.close();
}
