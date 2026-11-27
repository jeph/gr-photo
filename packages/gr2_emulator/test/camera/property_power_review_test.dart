import 'package:gr2_emulator/src/camera/property.dart';
import 'package:test/test.dart';

void main() {
  test('effect and color callbacks filter without changing raw settings', () {
    final properties = PropertyStore(
      initial: {
        Gr2Property.shootingMode: ShootingMode.auto,
        Gr2Property.effect: 15,
        Gr2Property.imageSettings: 3,
        Gr2Property.colorMode: 99,
      },
    );
    addTearDown(properties.dispose);
    expect(properties.get(Gr2Property.effect), 0);
    expect(properties.get(Gr2Property.colorMode), 3);
    expect(properties.getRaw(0x2b), 15);
    expect(properties.getRaw(0x2d), 99);
    // The saved Auto branch suppresses 15 specifically, not effect 7.
    properties.set(Gr2Property.effect, 7);
    expect(properties.get(Gr2Property.colorMode), 7);
    properties.set(Gr2Property.shootingMode, ShootingMode.movie);
    expect(properties.get(Gr2Property.colorMode), 3);
    expect(properties.getRaw(0x2b), 7);
    properties
      ..set(Gr2Property.shootingMode, ShootingMode.p)
      ..set(Gr2Property.effect, 12);
    expect(properties.get(Gr2Property.colorMode), 12);
  });

  test('drive evaluates colour and movie mode', () {
    final properties = PropertyStore(
      initial: {
        Gr2Property.shootingMode: ShootingMode.p,
        Gr2Property.contMode: 1,
        Gr2Property.effect: 7,
      },
    );
    addTearDown(properties.dispose);
    expect(properties.get(Gr2Property.contMode), 0);
    expect(properties.getRaw(0xf7), 1);
    properties.set(Gr2Property.effect, 5);
    expect(properties.get(Gr2Property.contMode), 1);
    properties.set(Gr2Property.shootingMode, ShootingMode.movie);
    expect(properties.get(Gr2Property.contMode), 0);
  });

  test('WB uses evaluated drive, preserving manual values', () {
    final properties = PropertyStore(
      initial: {
        Gr2Property.shootingMode: ShootingMode.movie,
        Gr2Property.wb: 1,
      },
    );
    addTearDown(properties.dispose);
    expect(properties.get(Gr2Property.wb), 0);
    expect(properties.getRaw(0xfe), 1);
    properties.set(Gr2Property.wb, 2);
    expect(properties.get(Gr2Property.wb), 2);
    properties.set(Gr2Property.shootingMode, ShootingMode.auto);
    expect(properties.get(Gr2Property.wb), 1);
    properties
      ..set(Gr2Property.shootingMode, ShootingMode.tv)
      ..set(Gr2Property.wb, 1);
    expect(properties.get(Gr2Property.wb), 1);
    properties.set(Gr2Property.contMode, ContMode.continuous);
    expect(properties.get(Gr2Property.wb), 0);
    properties
      ..set(Gr2Property.contMode, ContMode.single)
      ..set(Gr2Property.shootingMode, ShootingMode.m)
      ..set(Gr2Property.tv, TvValue.bulb);
    expect(properties.get(Gr2Property.wb), 1);
  });

  for (final tv in [TvValue.bulb, TvValue.time]) {
    test('M raw TV $tv evaluates numerically only when B/T is ineligible', () {
      final properties = PropertyStore(
        initial: {Gr2Property.shootingMode: ShootingMode.m, Gr2Property.tv: tv},
      );
      addTearDown(properties.dispose);
      final changes = <PropertyChange>[];
      properties.changes.listen(changes.add);
      expect(properties.get(Gr2Property.tv), tv);
      expect(changes, isEmpty);
      properties.set(Gr2Property.contMode, 1);
      expect(properties.get(Gr2Property.tv), -400);
      expect(properties.getRaw(0x16), tv);
      properties.set(Gr2Property.effect, 7);
      expect(properties.get(Gr2Property.contMode), 0);
      expect(properties.get(Gr2Property.tv), tv);
    });
  }

  test('TV getter covers every mode, sentinel and both numeric bounds', () {
    final properties = PropertyStore();
    addTearDown(properties.dispose);
    for (final mode in [0, 1, 2, 3, 4, 5, 6, 7, 260]) {
      properties
        ..set(Gr2Property.shootingMode, mode)
        ..set(Gr2Property.contMode, 1)
        ..set(Gr2Property.sv, 240);
      for (final raw in [
        -401,
        -200,
        288,
        577,
        TvValue.auto,
        TvValue.bulb,
        TvValue.time,
      ]) {
        properties.set(Gr2Property.tv, raw);
        final int expected;
        if (mode < 4 || mode > 6) {
          expected = TvValue.auto;
        } else if (raw == TvValue.bulb || raw == TvValue.time) {
          expected = mode == 6 ? -400 : -144;
        } else {
          expected = raw.clamp(mode == 6 ? -400 : -144, mode == 4 ? 576 : 544);
        }
        expect(
          properties.get(Gr2Property.tv),
          expected,
          reason: 'mode=$mode raw=$raw',
        );
        expect(properties.getRaw(0x16), raw);
      }
    }
  });

  test('TV upper bound follows raw AV table including unmatched values', () {
    final properties = PropertyStore(
      initial: {Gr2Property.tv: 600, Gr2Property.sv: 240},
    );
    addTearDown(properties.dispose);
    for (final mode in [ShootingMode.tv, ShootingMode.tav, ShootingMode.m]) {
      properties.set(Gr2Property.shootingMode, mode);
      for (var index = 0; index < 16; index++) {
        properties.set(Gr2Property.av, 144 + index * 16);
        final upper = mode == ShootingMode.tv || index >= 6
            ? 576
            : (index >= 4 ? 560 : 544);
        expect(
          properties.get(Gr2Property.tv),
          upper,
          reason: 'mode=$mode apertureIndex=$index',
        );
      }
      for (final av in [-1, 0, 145, 400, 10000101, 0x10090]) {
        properties.set(Gr2Property.av, av);
        expect(properties.get(Gr2Property.tv), 576, reason: 'raw AV=$av');
        expect(properties.getRaw(0x17), av);
      }
    }
  });

  test('TV lower bound uses evaluated sensitivity', () {
    final properties = PropertyStore(
      initial: {Gr2Property.shootingMode: ShootingMode.m, Gr2Property.tv: -500},
    );
    addTearDown(properties.dispose);
    for (final (raw, sv, tv) in [
      (10000401, 240, -400),
      (10000403, 240, -400),
      (496, 480, -400),
      (528, 528, -240),
      (240, 240, -400),
    ]) {
      properties.set(Gr2Property.sv, raw);
      expect(properties.get(Gr2Property.sv), sv);
      expect(properties.get(Gr2Property.tv), tv, reason: 'raw SV=$raw');
      expect(properties.getRaw(0x110), raw);
      expect(properties.getRaw(0x16), -500);
    }
  });

  // research/protocol/gr2-http-api.md §5 (FUN_a00dc0d0): ISO step 0 rounds
  // 240 to 608 down to a whole stop and leaves 624 and above alone, so ISO
  // 16000 and 20000 read back as 12800.
  test('whole-stop rounding ends at ISO 20000', () {
    final properties = PropertyStore(
      initial: {Gr2Property.shootingMode: ShootingMode.m},
    );
    addTearDown(properties.dispose);
    for (final (raw, sv) in [(592, 576), (608, 576), (624, 624), (640, 640)]) {
      properties.set(Gr2Property.sv, raw);
      expect(properties.get(Gr2Property.sv), sv, reason: 'raw SV=$raw');
    }
  });

  // research/protocol/gr2-http-api.md §5: the SV getter reads the exposure
  // mode, the frame-rate getter its own value and the colour mode the
  // effect on their low byte (FUN_a00dc1bc, FUN_a00dc972, FUN_a00dab40).
  test('getters read the mode, frame rate and effect on their low byte', () {
    final properties = PropertyStore(
      initial: {
        Gr2Property.shootingMode: 0x100 | ShootingMode.tav,
        Gr2Property.sv: 240,
        Gr2Property.movieSize: 0x4380780,
        Gr2Property.frameRate: 0x100,
        Gr2Property.effect: 0x105,
      },
    );
    addTearDown(properties.dispose);
    expect(properties.get(Gr2Property.sv), 10000401);
    expect(properties.get(Gr2Property.frameRate), 2);
    expect(properties.get(Gr2Property.colorMode), 5);
  });

  test('SV is ISO AUTO-HI in auto and ISO AUTO in movie', () {
    final properties = PropertyStore(
      initial: {Gr2Property.shootingMode: ShootingMode.m, Gr2Property.sv: 240},
    );
    addTearDown(properties.dispose);
    expect(properties.get(Gr2Property.sv), 240);
    properties.set(Gr2Property.shootingMode, ShootingMode.auto);
    expect(properties.get(Gr2Property.sv), 10000403);
    properties.set(Gr2Property.shootingMode, ShootingMode.movie);
    expect(properties.get(Gr2Property.sv), 10000401);
  });

  PropertyStore store(Map<Gr2Property, int> initial) {
    final properties = PropertyStore(initial: initial);
    addTearDown(properties.dispose);
    return properties;
  }

  test('AV is AV_AUTO outside AV, TAV and M, else clamped to 144..384', () {
    final properties = store({Gr2Property.av: 100});
    for (final (mode, raw, value) in [
      (ShootingMode.auto, 160, 10000101),
      (ShootingMode.p, 160, 10000101),
      (ShootingMode.tv, 160, 10000101),
      (ShootingMode.movie, 160, 10000101),
      (ShootingMode.av, 160, 160),
      (ShootingMode.tav, 100, 144),
      (ShootingMode.m, 400, 384),
    ]) {
      properties
        ..set(Gr2Property.shootingMode, mode)
        ..set(Gr2Property.av, raw);
      expect(properties.get(Gr2Property.av), value, reason: 'mode $mode');
      expect(properties.getRaw(0x17), raw);
    }
  });

  test('exposure compensation: 0 in M, ±4 EV, ±2 EV in movie', () {
    final properties = store({Gr2Property.shootingMode: ShootingMode.p});
    for (final (mode, raw, value) in [
      (ShootingMode.p, 300, 192),
      (ShootingMode.p, -300, -192),
      (ShootingMode.av, 32, 32),
      (ShootingMode.movie, 150, 96),
      (ShootingMode.movie, -150, -96),
      (ShootingMode.m, 32, 0),
    ]) {
      properties
        ..set(Gr2Property.shootingMode, mode)
        ..set(Gr2Property.expComp, raw);
      expect(properties.get(Gr2Property.expComp), value, reason: '$mode');
      expect(properties.getRaw(0xfd), raw);
    }
  });

  test('metering is multi in auto, movie, face and tracking AF', () {
    final properties = store({
      Gr2Property.shootingMode: ShootingMode.p,
      Gr2Property.expMetering: 1,
    });
    expect(properties.get(Gr2Property.expMetering), 1);
    properties.set(Gr2Property.focus, FocusSetting.faceDetect);
    expect(properties.get(Gr2Property.expMetering), 0);
    properties.set(Gr2Property.focus, FocusSetting.tracking);
    expect(properties.get(Gr2Property.expMetering), 0);
    properties.set(Gr2Property.focus, FocusSetting.multiAuto);
    for (final mode in [ShootingMode.auto, ShootingMode.movie]) {
      properties.set(Gr2Property.shootingMode, mode);
      expect(properties.get(Gr2Property.expMetering), 0);
    }
    properties.set(Gr2Property.shootingMode, ShootingMode.av);
    expect(properties.get(Gr2Property.expMetering), 1);
    expect(properties.getRaw(0x2a), 1);
  });

  test('focus follows mode and colour mode', () {
    final properties = store({
      Gr2Property.shootingMode: ShootingMode.p,
      Gr2Property.focus: FocusSetting.multiAuto,
    });
    expect(properties.get(Gr2Property.focus), FocusSetting.multiAuto);
    properties.set(Gr2Property.shootingMode, ShootingMode.auto);
    expect(properties.get(Gr2Property.focus), FocusSetting.faceDetect);
    properties.set(Gr2Property.shootingMode, ShootingMode.movie);
    expect(properties.get(Gr2Property.focus), FocusSetting.movie);
    properties.set(Gr2Property.focus, FocusSetting.manual);
    expect(properties.get(Gr2Property.focus), FocusSetting.manual);
    properties
      ..set(Gr2Property.shootingMode, ShootingMode.p)
      ..set(Gr2Property.focus, FocusSetting.multiAuto)
      ..set(Gr2Property.effect, 15);
    expect(properties.get(Gr2Property.focus), FocusSetting.spot);
    properties
      ..set(Gr2Property.effect, 0)
      ..set(Gr2Property.focus, FocusSetting.tracking);
    expect(properties.get(Gr2Property.focus), FocusSetting.tracking);
    properties.set(Gr2Property.focus, FocusSetting.movie);
    expect(properties.get(Gr2Property.focus), FocusSetting.multiAuto);
    properties
      ..set(Gr2Property.focus, FocusSetting.snap)
      ..set(Gr2Property.effect, 20);
    expect(properties.get(Gr2Property.focus), FocusSetting.faceDetect);
    expect(properties.getRaw(0x26), FocusSetting.snap);
  });

  test('flash compensation needs the flash and a still mode', () {
    final properties = store({
      Gr2Property.shootingMode: ShootingMode.p,
      Gr2Property.flash: 2,
      Gr2Property.popupStatus: 1,
      Gr2Property.flashExpDelta: 16,
    });
    expect(properties.get(Gr2Property.flashExpDelta), 16);
    properties.set(Gr2Property.popupStatus, 0);
    expect(properties.get(Gr2Property.flash), 0);
    expect(properties.get(Gr2Property.flashExpDelta), 0);
    properties
      ..set(Gr2Property.popupStatus, 1)
      ..set(Gr2Property.shootingMode, ShootingMode.movie);
    expect(properties.get(Gr2Property.flashExpDelta), 0);
    properties.set(Gr2Property.shootingMode, ShootingMode.p);
    expect(properties.get(Gr2Property.flashExpDelta), 16);
  });

  test('flash compensation follows the evaluated flash setting', () {
    // research/protocol/gr2-http-api.md §5.4: FUN_a00db30e reads the
    // evaluated flash (FUN_a00db25e), which is 0 with a drive other than
    // single or with focus target, 2 in auto, and otherwise the setting;
    // 0 and 6 give no compensation.
    final properties = store({
      Gr2Property.shootingMode: ShootingMode.p,
      Gr2Property.flash: 2,
      Gr2Property.popupStatus: 1,
      Gr2Property.flashExpDelta: 16,
      Gr2Property.contMode: ContMode.continuous,
    });
    expect(properties.get(Gr2Property.flashExpDelta), 0);
    properties
      ..set(Gr2Property.contMode, ContMode.single)
      ..set(Gr2Property.focus, FocusSetting.target);
    expect(properties.get(Gr2Property.flashExpDelta), 0);
    properties
      ..set(Gr2Property.focus, FocusSetting.multiAuto)
      ..set(Gr2Property.flash, 6);
    expect(properties.get(Gr2Property.flashExpDelta), 0);
    properties.set(Gr2Property.shootingMode, ShootingMode.auto);
    expect(properties.get(Gr2Property.flash), 2);
    expect(properties.get(Gr2Property.flashExpDelta), 16);
  });

  test('tracking focus follows the colour mode in still modes', () {
    // research/protocol/gr2-http-api.md §5.4 (FUN_a00db464): colour modes
    // 7 to 12 and 14 read multiauto, 15 reads spot, 13 keeps tracking.
    final properties = store({
      Gr2Property.shootingMode: ShootingMode.p,
      Gr2Property.focus: FocusSetting.tracking,
    });
    for (var effect = 7; effect <= 15; effect++) {
      properties.set(Gr2Property.effect, effect);
      expect(properties.get(Gr2Property.focus), switch (effect) {
        13 => FocusSetting.tracking,
        15 => FocusSetting.spot,
        _ => FocusSetting.multiAuto,
      }, reason: 'effect $effect');
    }
  });

  test('movie mode drops some effects and some colour modes force a single '
      'drive', () {
    // research/protocol/gr2-http-api.md §5.4: FUN_a00dab64 reads effects
    // 7, 12, 13, 15, 16, 17 and 19 as 0 in movie mode, and FUN_a00daef6
    // reads the drive as single with colour modes 7, 12, 16, 17 and 19.
    const dropped = {7, 12, 13, 15, 16, 17, 19};
    const single = {7, 12, 16, 17, 19};
    final properties = store({Gr2Property.shootingMode: ShootingMode.movie});
    for (var effect = 1; effect <= 19; effect++) {
      properties
        ..set(Gr2Property.shootingMode, ShootingMode.movie)
        ..set(Gr2Property.effect, effect);
      expect(
        properties.get(Gr2Property.effect),
        dropped.contains(effect) ? 0 : effect,
        reason: 'effect $effect',
      );
      properties
        ..set(Gr2Property.shootingMode, ShootingMode.p)
        ..set(Gr2Property.contMode, ContMode.continuous);
      expect(
        properties.get(Gr2Property.contMode),
        single.contains(effect) ? ContMode.single : ContMode.continuous,
        reason: 'colour mode $effect',
      );
    }
  });

  test('aspect is 3:2 with the shift-crop colour mode', () {
    final properties = store({
      Gr2Property.shootingMode: ShootingMode.p,
      Gr2Property.pictAspect: PictAspect.fourThree,
    });
    expect(properties.get(Gr2Property.pictAspect), PictAspect.fourThree);
    properties.set(Gr2Property.effect, 15);
    expect(properties.get(Gr2Property.pictAspect), PictAspect.threeTwo);
    expect(properties.getRaw(0x1d), PictAspect.fourThree);
  });

  test('60p and 50p read 30p at 640x480 and 1920x1080', () {
    final properties = store({});
    for (final (size, raw, value) in [
      (0x4380780, 0, 2),
      (0x4380780, 1, 2),
      (0x4380780, 3, 3),
      (0x1e00280, 0, 2),
      (0x2d00500, 0, 0),
      (0x2d00500, 1, 1),
    ]) {
      properties
        ..set(Gr2Property.movieSize, size)
        ..set(Gr2Property.frameRate, raw);
      expect(
        properties.get(Gr2Property.frameRate),
        value,
        reason: 'size $size raw $raw',
      );
    }
  });

  test('self-timer is 0 in movie, burst, B/T; custom also in tracking', () {
    final properties = store({
      Gr2Property.shootingMode: ShootingMode.p,
      Gr2Property.selfTimer: 2,
    });
    expect(properties.get(Gr2Property.selfTimer), 2);
    properties.set(Gr2Property.shootingMode, ShootingMode.movie);
    expect(properties.get(Gr2Property.selfTimer), 0);
    properties
      ..set(Gr2Property.shootingMode, ShootingMode.p)
      ..set(Gr2Property.contMode, ContMode.continuous);
    expect(properties.get(Gr2Property.selfTimer), 0);
    properties
      ..set(Gr2Property.contMode, ContMode.single)
      ..set(Gr2Property.shootingMode, ShootingMode.m)
      ..set(Gr2Property.tv, TvValue.bulb);
    expect(properties.get(Gr2Property.selfTimer), 0);
    properties
      ..set(Gr2Property.shootingMode, ShootingMode.p)
      ..set(Gr2Property.focus, FocusSetting.tracking);
    expect(properties.get(Gr2Property.selfTimer), 2);
    properties.set(Gr2Property.selfTimer, 3);
    expect(properties.get(Gr2Property.selfTimer), 0);
    properties.set(Gr2Property.focus, FocusSetting.multiAuto);
    expect(properties.get(Gr2Property.selfTimer), 3);
    expect(properties.getRaw(0x1a), 3);
  });
}
