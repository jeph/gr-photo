import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gr_camera/src/platform/pairing_setting.dart';
import 'package:gr_protocol/gr_protocol.dart';

/// [PlatformPairingSetting] against its method channel, with the lines the
/// root process prints (`PairingSettingScript.swift`).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('io.jeph.grphoto/pairing-setting');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<List<Object?>> calls;
  late Object? Function(MethodCall call) reply;
  late List<TraceEvent> trace;
  late PlatformPairingSetting setting;

  setUp(() {
    calls = [];
    trace = [];
    reply = (_) => null;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add([call.method, call.arguments]);
      return reply(call);
    });
    setting = PlatformPairingSetting(trace: trace.add);
  });

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  Future<void> native(String method, [Object? arguments]) =>
      messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall(method, arguments)),
        (_) {},
      );

  Matcher failsWith(PairingSettingFailure failure) => throwsA(
    isA<PairingSettingException>().having((e) => e.failure, 'failure', failure),
  );

  test('the setting is in effect once the root process says so, and put back '
      'when it is told to finish', () async {
    final hold = await setting.turnOn();
    await native('line', 'before none');
    await native('line', 'on');
    await hold.inEffect;
    final released = hold.release();
    await native('line', 'restored');
    await native('ended');
    await released;
    await hold.ended;
    expect(calls, [
      ['turnOn', null],
      ['finish', null],
    ]);
    expect(
      [for (final e in trace) e.fields['line']],
      ['before none', 'on', 'restored', null],
    );
  });

  test('a setting without effect fails, already put back', () async {
    final hold = await setting.turnOn();
    await native('line', 'notInEffect');
    await expectLater(
      hold.inEffect,
      failsWith(PairingSettingFailure.notInEffect),
    );
    await native('line', 'restored');
    await native('ended');
    await hold.release();
    expect(calls, hasLength(1), reason: 'nobody is left to be told');
  });

  test('a root process that finds the setting held by another one has changed '
      'nothing', () async {
    final hold = await setting.turnOn();
    await native('line', 'inUse');
    await expectLater(hold.inEffect, failsWith(PairingSettingFailure.inUse));
    await native('ended');
    await expectLater(hold.release(), failsWith(PairingSettingFailure.inUse));
  });

  test(
    'a root process that ends without a word has put nothing back',
    () async {
      final hold = await setting.turnOn();
      await native('ended');
      await expectLater(
        hold.inEffect,
        failsWith(PairingSettingFailure.notInEffect),
      );
      await expectLater(
        hold.release(),
        failsWith(PairingSettingFailure.notRestored),
      );
    },
  );

  for (final (code, failure) in [
    ('declined', PairingSettingFailure.declined),
    ('unavailable', PairingSettingFailure.unavailable),
    ('invalid', PairingSettingFailure.unavailable),
  ]) {
    test('the native error $code is ${failure.name}, and it can be tried '
        'again', () async {
      reply = (_) => throw PlatformException(code: code);
      await expectLater(setting.turnOn(), failsWith(failure));
      reply = (_) => null;
      await setting.turnOn();
    });
  }

  test('a leftover is put back to the value in its note', () async {
    const note = PairingSettingRecord(previous: 3);
    final done = setting.putBack(note);
    await pumpEventQueue();
    await native('line', 'restored');
    await native('ended');
    await done;

    final failed = setting.putBack(const PairingSettingRecord(previous: null));
    await pumpEventQueue();
    await native('line', 'notRestored');
    final check = expectLater(
      failed,
      failsWith(PairingSettingFailure.notRestored),
    );
    await native('ended');
    await check;
    expect(calls, [
      [
        'putBack',
        {'previous': 3},
      ],
      ['putBack', <String, int>{}],
    ]);
  });

  test('the note tells no value from no note', () async {
    reply = (_) => null;
    expect(await setting.record(), isNull);
    reply = (_) => <String, Object?>{};
    expect(await setting.record(), const PairingSettingRecord(previous: null));
    reply = (_) => {'previous': 3};
    expect(await setting.record(), const PairingSettingRecord(previous: 3));

    calls.clear();
    await setting.setRecord(const PairingSettingRecord(previous: null));
    await setting.setRecord(null);
    expect(calls, [
      ['setRecord', <String, int>{}],
      ['setRecord', null],
    ]);
  });
}
