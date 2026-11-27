import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:gr2_emulator/src/camera/change.dart';
import 'package:gr2_emulator/src/camera/poller.dart';
import 'package:gr2_emulator/src/camera/property.dart';
import 'package:test/test.dart';

/// The ten settings of table `0xa03392d8`, listed here rather than read
/// from [ChangePoller.watched] so that dropping one there fails a test.
const List<Gr2Property> _watched = [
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

List<int> _readings(PropertyStore properties) => [
  for (final property in _watched) properties.get(property),
];

void main() {
  // FUN_a02a8a6e compares the ten settings every 2000 ms and posts
  // `camera` when one differs (research/protocol/gr2-http-api.md §10).
  // Each case changes one setting so that no other of the ten reads
  // differently. Aperture and shutter speed read as set in M (P reads
  // both as auto), and other settings follow the mode and drive mode.
  final cases = <(Gr2Property, Map<Gr2Property, int>, int)>[
    (Gr2Property.av, {Gr2Property.shootingMode: ShootingMode.m}, 1),
    (Gr2Property.tv, {Gr2Property.shootingMode: ShootingMode.m}, 1),
    (Gr2Property.sv, {Gr2Property.shootingMode: ShootingMode.m}, 1),
    (Gr2Property.expComp, {Gr2Property.shootingMode: ShootingMode.p}, 1),
    (Gr2Property.wb, {Gr2Property.shootingMode: ShootingMode.p}, 1),
    (Gr2Property.shootingMode, {Gr2Property.shootingMode: ShootingMode.p}, 6),
    (
      Gr2Property.contMode,
      {Gr2Property.shootingMode: ShootingMode.p, Gr2Property.contMode: 1},
      1,
    ),
    (
      Gr2Property.shootingSequence,
      {Gr2Property.shootingMode: ShootingMode.p},
      1,
    ),
    (Gr2Property.pictSize, {Gr2Property.shootingMode: ShootingMode.p}, 1),
    (Gr2Property.pictAspect, {Gr2Property.shootingMode: ShootingMode.p}, 1),
  ];
  for (final (property, setup, step) in cases) {
    test('a change of ${property.name} posts a camera line after 2 s', () {
      fakeAsync((async) {
        final properties = PropertyStore();
        setup.forEach(properties.set);
        final poller = ChangePoller(properties)
          ..start()
          ..settle();
        final events = <ChangeEvent>[];
        final subscription = poller.events.listen(events.add);
        async.elapse(const Duration(seconds: 2));
        expect(events, isEmpty);

        final before = _readings(properties);
        properties.set(property, properties.get(property) + step);
        final after = _readings(properties);
        expect(
          [
            for (var i = 0; i < _watched.length; i++)
              if (before[i] != after[i]) _watched[i],
          ],
          [property],
        );

        async.elapse(const Duration(milliseconds: 1999));
        expect(events, isEmpty);
        async.elapse(const Duration(milliseconds: 1));
        expect(events, [isA<CameraChange>()]);
        async.elapse(const Duration(seconds: 2));
        expect(events, hasLength(1));
        unawaited(subscription.cancel());
        poller.stop();
        unawaited(properties.dispose());
        async.flushMicrotasks();
      });
    });
  }
}
