import 'dart:async';

import 'package:gr_protocol/gr_protocol.dart';

/// Wraps a [PairingSetting] so every call, with its arguments and outcome,
/// and the end of every hold reach [TraceChannel.ble].
final class TracingPairingSetting implements PairingSetting {
  /// Traces every call on the wrapped setting to the trace sink.
  new(this._inner, this._trace);

  final PairingSetting _inner;
  final TraceSink _trace;

  @override
  Future<int?> value() => _traced('value', _inner.value);

  @override
  Future<bool> isHeld() => _traced('isHeld', _inner.isHeld);

  @override
  Future<PairingSettingRecord?> record() =>
      _traced('record', _inner.record, outcome: (record) => record?.toString());

  @override
  Future<void> setRecord(PairingSettingRecord? record) => _traced(
    'setRecord',
    () => _inner.setRecord(record),
    fields: {'record': record?.toString()},
  );

  @override
  Future<PairingSettingHold> turnOn({PairingSettingRecord? leftover}) async {
    final hold = await _traced(
      'turnOn',
      () => _inner.turnOn(leftover: leftover),
      fields: {'leftover': leftover?.toString()},
      outcome: (_) => 'approved',
    );
    unawaited(hold.ended.then((_) => _emit(TraceDirection.inbound, 'ended')));
    return _TracingHold(hold, this);
  }

  @override
  Future<void> putBack(PairingSettingRecord leftover) => _traced(
    'putBack',
    () => _inner.putBack(leftover),
    fields: {'leftover': '$leftover'},
  );

  /// Runs [call], traced as [name]; [outcome] words what it returned.
  Future<T> _traced<T>(
    String name,
    Future<T> Function() call, {
    Map<String, Object?> fields = const {},
    Object? Function(T result)? outcome,
  }) async {
    _emit(TraceDirection.outbound, name, fields);
    final watch = Stopwatch()..start();
    try {
      final result = await call();
      _emit(TraceDirection.inbound, '$name.done', {
        if (null is! T || result != null)
          'result': outcome == null ? result : outcome(result),
        'ms': watch.elapsedMilliseconds,
      });
      return result;
    } catch (e) {
      _emit(TraceDirection.inbound, '$name.error', {
        'error': '$e',
        'ms': watch.elapsedMilliseconds,
      });
      rethrow;
    }
  }

  void _emit(
    TraceDirection direction,
    String kind, [
    Map<String, Object?> fields = const {},
  ]) => _trace(
    TraceEvent(
      channel: TraceChannel.ble,
      direction: direction,
      kind: 'pairingSetting.$kind',
      fields: fields,
    ),
  );
}

final class _TracingHold implements PairingSettingHold {
  new(this._inner, this._setting);

  final PairingSettingHold _inner;
  final TracingPairingSetting _setting;

  @override
  Future<void> get inEffect =>
      _setting._traced('inEffect', () => _inner.inEffect);

  @override
  Future<void> get ended => _inner.ended;

  @override
  Future<void> release() => _setting._traced('release', _inner.release);
}
