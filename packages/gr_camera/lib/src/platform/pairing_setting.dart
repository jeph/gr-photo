import 'dart:async';

import 'package:flutter/services.dart';
import 'package:gr_protocol/gr_protocol.dart';

/// macOS's [PairingSetting], over the `io.jeph.grphoto/pairing-setting`
/// method channel, served by this package's native code.
///
/// Changing the setting takes root: after the user's approval the native
/// side starts one short-lived root process, whose output lines arrive here
/// (`PairingSettingScript.swift`). Every line goes to [TraceChannel.ble];
/// calls and their outcomes are traced by the environment's
/// `TracingPairingSetting`.
final class PlatformPairingSetting implements PairingSetting {
  /// The setting on the native method channel, logging to the trace sink.
  new({
    required this._trace,
    this._channel = const MethodChannel('io.jeph.grphoto/pairing-setting'),
  }) {
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'line':
          final line = call.arguments as String;
          _emit('line', {'line': line});
          _step?._onLine(line);
        case 'ended':
          _emit('ended');
          _step?._onEnd();
          _step = null;
      }
    });
  }

  final TraceSink _trace;
  final MethodChannel _channel;

  /// The root process the native side was asked for; it runs one at a time.
  _RootStep? _step;

  @override
  Future<int?> value() => _channel.invokeMethod<int>('value');

  @override
  Future<bool> isHeld() async =>
      (await _channel.invokeMethod<bool>('isHeld')) ?? false;

  @override
  Future<PairingSettingRecord?> record() async {
    final note = await _channel.invokeMapMethod<String, int>('record');
    if (note == null) return null;
    return PairingSettingRecord(previous: note['previous']);
  }

  @override
  Future<void> setRecord(PairingSettingRecord? record) =>
      _channel.invokeMethod<void>('setRecord', _note(record));

  @override
  Future<PairingSettingHold> turnOn({PairingSettingRecord? leftover}) =>
      _start('turnOn', leftover);

  @override
  Future<void> putBack(PairingSettingRecord leftover) async {
    final step = await _start('putBack', leftover);
    await step._restored();
  }

  Future<_RootStep> _start(String method, PairingSettingRecord? record) async {
    if (_step != null) {
      throw const PairingSettingException(
        PairingSettingFailure.unavailable,
        'a root process runs already',
      );
    }
    // Its first line can follow the answer at once.
    final step = _step = _RootStep(_channel);
    try {
      await _channel.invokeMethod<void>(method, _note(record));
    } on PlatformException catch (e) {
      _step = null;
      throw PairingSettingException(
        e.code == 'declined'
            ? PairingSettingFailure.declined
            : PairingSettingFailure.unavailable,
        '${e.code}: ${e.message}',
      );
    }
    return step;
  }

  static Map<String, int>? _note(PairingSettingRecord? record) =>
      record == null ? null : {'previous': ?record.previous};

  void _emit(String kind, [Map<String, Object?> fields = const {}]) => _trace(
    TraceEvent(
      channel: TraceChannel.ble,
      direction: TraceDirection.inbound,
      kind: 'pairingSetting.native.$kind',
      fields: fields,
    ),
  );
}

final class _RootStep implements PairingSettingHold {
  new(this._channel) {
    // Whoever holds the setting may let go of it without having asked.
    _inEffect.future.ignore();
  }

  /// More than the root process takes to give up by itself.
  static const _patience = Duration(seconds: 60);

  final MethodChannel _channel;
  final Completer<void> _inEffect = Completer();
  final Completer<void> _ended = Completer();
  bool _saidRestored = false;
  bool _saidInUse = false;

  @override
  Future<void> get inEffect => _inEffect.future.timeout(
    _patience,
    onTimeout: () => throw const PairingSettingException(
      PairingSettingFailure.notInEffect,
      'the root process said nothing',
    ),
  );

  @override
  Future<void> get ended => _ended.future;

  @override
  Future<void> release() async {
    if (!_ended.isCompleted) await _channel.invokeMethod<void>('finish');
    await _restored();
  }

  /// Waits for the root process to end and say that it put the setting
  /// back.
  Future<void> _restored() async {
    await _ended.future.timeout(
      _patience,
      onTimeout: () => throw const PairingSettingException(
        PairingSettingFailure.notRestored,
        'the root process still runs',
      ),
    );
    if (_saidRestored) return;
    if (_saidInUse) throw _inUse;
    throw const PairingSettingException(
      PairingSettingFailure.notRestored,
      'the root process did not put the setting back',
    );
  }

  void _onLine(String line) {
    switch (line) {
      case 'on':
        if (!_inEffect.isCompleted) _inEffect.complete();
      case 'inUse':
        _saidInUse = true;
        _failInEffect(_inUse);
      case 'notInEffect':
        _failInEffect(
          const PairingSettingException(
            PairingSettingFailure.notInEffect,
            'Bluetooth does not say that it runs with the setting',
          ),
        );
      case 'restored':
        _saidRestored = true;
    }
  }

  void _onEnd() {
    _failInEffect(
      const PairingSettingException(
        PairingSettingFailure.notInEffect,
        'the root process ended',
      ),
    );
    _ended.complete();
  }

  void _failInEffect(PairingSettingException why) {
    if (!_inEffect.isCompleted) _inEffect.completeError(why);
  }

  static const _inUse = PairingSettingException(
    PairingSettingFailure.inUse,
    'another copy of the app holds the setting',
  );
}
