import 'package:gr2_emulator/src/wire/c_text.dart';
import 'package:gr2_emulator/src/wire/exposure_values.dart';
import 'package:gr2_emulator/src/wire/json_writer.dart';
import 'package:gr2_emulator/src/wire/tables.dart';
import 'package:test/test.dart';

void main() {
  group('firmware byte strings and numbers', () {
    test('NUL termination and ASCII folding do not decode requests', () {
      expect(cString('abc\x00tail'), 'abc');
      expect(cEqualsIgnoreCase('AUTO', 'auto'), isTrue);
      expect(cEqualsIgnoreCase('é', 'É'), isFalse);
      expect(cMatchesIgnoreCaseAt('x&INFO=2', 2, 'info='), isTrue);
      expect(cMatchesIgnoreCaseAt('x', 1, 'info='), isFalse);
      expect(cString('%2B0.3'), '%2B0.3');
    });

    test('strtol reads decimal prefixes and saturates signed words', () {
      const cases = <String, int>{
        '': 0,
        'garbage': 0,
        '12abc': 12,
        ' +12tail': 12,
        '\t\n\v\f\r -5,2': -5,
        '0x10': 0,
        '--1': 0,
        '2147483647': 2147483647,
        '2147483648': 2147483647,
        '-2147483648': -2147483648,
        '-2147483649': -2147483648,
        '999999999999999999999999': 2147483647,
        '-999999999999999999999999': -2147483648,
      };
      for (final entry in cases.entries) {
        expect(cStrtol(entry.key), entry.value, reason: entry.key);
      }
      expect(cFormatInt(0xffffffff), '-1');
      expect(cFormatFixed(-double.parse('0')), '-0.000000');
      expect(cFormatFixed(2.8, fractionDigits: 1), '2.8');
      expect(cZeroPadded(7, 4), '0007');
      expect(cDateTimeText(2026, 2, 31, 1, 2, 3), '2026-02-31T01:02:03');
    });
  });

  group('WebJSON bytes', () {
    test('objects, arrays, numbers and nested array objects', () {
      final nested = WireJsonObject()..addString('name', 'sd1');
      final values = WireJsonArray()
        ..addInt(1)
        ..addString('')
        ..addObject(nested);
      final object = WireJsonObject.ok()
        ..addArray('values', values)
        ..addBool('captured', value: false);
      expect(
        object.serialize(),
        '{\n"errCode" : 200,\n"errMsg" : "OK",\n'
        '"values" : [1,"",{\n"name" : "sd1"\n}],\n'
        '"captured" : false\n}',
      );
      expect(WireJsonObject().serialize(), '{}');
      expect(WireJsonArray().serialize(), '[]');
      expect(WireJsonArray.ofStrings(['a', 'b']).serialize(), '["a","b"]');
      expect(WireJsonArray.ofInts([0, 1]).serialize(), '[0,1]');
    });

    test('strings are unescaped C strings', () {
      final object = WireJsonObject()
        ..addString('s', 'quote"slash\\\n\x00ignored');
      expect(object.serialize(), '{\n"s" : "quote"slash\\\n"\n}');
    });

    test('following channel overwrites the quote at 63 bytes', () {
      for (final count in [62, 63, 64]) {
        final key = 'A' * count;
        final object = WireJsonObject()
          ..addString('key', key)
          ..addInt('channel', 6);
        final value = count == 62 ? '"$key"' : '"${'A' * 63}';
        expect(
          object.serialize(),
          '{\n"key" : $value,\n"channel" : 6\n}',
          reason: '$count bytes',
        );
      }
    });

    test('a string that is the last member is not truncated', () {
      final long = 'x' * 100;
      expect(
        (WireJsonObject()..addString('last', long)).serialize(),
        '{\n"last" : "$long"\n}',
      );
    });

    test('array string fields have their own 24-byte boundary', () {
      final array = WireJsonArray()
        ..addString('x' * 23)
        ..addString('end');
      expect(array.serialize(), '["${'x' * 23},"end"]');
    });
  });

  group('documented exposure lists and values', () {
    test('aperture and shutter lists reproduce every documented byte', () {
      expect(
        avListTexts(shootingMode: ExposureMode.manual).join(','),
        '2.8,3.2,3.5,4.0,4.5,5.0,5.6,6.3,7.1,8.0,9.0,10,11,13,14,16',
      );
      expect(
        tvListTexts(shootingMode: ExposureMode.manual).join(','),
        '1.4000,1.3200,1.2500,1.2000,1.1600,1.1250,1.1000,1.800,'
        '1.640,1.500,1.400,1.320,1.250,1.200,1.160,1.125,1.100,'
        '1.80,1.60,1.50,1.40,1.30,1.25,1.20,1.15,1.13,1.10,'
        '1.8,1.6,1.5,1.4,1.3,10.25,1.2,10.16,10.13,1.1,13.10,'
        '16.10,2.1,25.10,32.10,4.1,5.1,6.1,8.1,10.1,13.1,'
        '15.1,20.1,25.1,30.1,60.1,120.1,240.1,300.1',
      );
      expect(avListTexts(shootingMode: ExposureMode.movie), isEmpty);
      expect(tvListTexts(shootingMode: ExposureMode.movie), isEmpty);
    });

    test(
      'sensitivity and compensation names keep signs and special values',
      () {
        expect(
          svListTexts(shootingMode: ExposureMode.manual).join(','),
          'auto,auto_hi,100,125,160,200,250,320,400,500,640,800,1000,'
          '1250,1600,2000,2500,3200,4000,5000,6400,8000,10000,12800,'
          '16000,20000,25600',
        );
        expect(
          svListTexts(shootingMode: ExposureMode.shutterAperturePriority),
          ['auto', 'auto_hi'],
        );
        expect(
          xvListTexts().join(','),
          '-4.0,-3.7,-3.3,-3.0,-2.7,-2.3,-2.0,-1.7,-1.3,-1.0,-0.7,'
          '-0.3,0.0,+0.3,+0.7,+1.0,+1.3,+1.7,+2.0,+2.3,+2.7,+3.0,'
          '+3.3,+3.7,+4.0',
        );
        expect(flashxvListTexts().length, 13);
        expect(parseXvText('+4.0'), 192);
        expect(parseXvText('0.3'), isNull);
        expect(parseXvText('%2B0.3'), isNull);
        expect(parseAvText('4'), isNull);
        expect(parseAvText('4.0'), 192);
        expect(parseTvText('b'), ExposureValue.tvBulb);
        // research/protocol/gr2-http-api.md §7.1: `auto`, `B` and `T` are
        // special entries of the av and tv tables.
        expect(parseAvText('auto'), ExposureValue.avAuto);
        expect(parseTvText('auto'), ExposureValue.tvAuto);
        expect(parseTvText('T'), ExposureValue.tvTime);
        // The special table at 0xa03415b0 maps `auto`, the first svList
        // entry in every mode (research/protocol/gr2-http-api.md §7.1).
        expect(parseSvText('auto'), ExposureValue.svAuto);
        expect(parseSvText('AUTO_HI'), ExposureValue.svAutoHi);
        expect(parseSvText('off'), 720);
        // Only the 25 third-stop ISO numbers of svList parse
        // (research/protocol/gr2-http-api.md §7.1).
        expect(parseSvText('100'), isNotNull);
        expect(parseSvText('150'), isNull);
      },
    );

    test('rounding, clamping and absent metering are explicit', () {
      expect(exposureTableRow(-4), 89);
      expect(exposureTableRow(4), 91);
      expect(exposureTableRow(-1000), 0);
      expect(exposureTableRow(1000), 180);
      expect(
        avParameterText(
          shootingMode: ExposureMode.program,
          locked: false,
          programShift: false,
          av: 192,
          avEval: 144,
        ),
        '',
      );
      expect(
        avParameterText(
          shootingMode: ExposureMode.program,
          locked: false,
          programShift: true,
          av: 192,
          avEval: 144,
        ),
        '2.8',
      );
      expect(
        tvParameterText(
          shootingMode: ExposureMode.shutterPriority,
          locked: true,
          programShift: false,
          tv: 576,
          tvEval: 384,
        ),
        '1.250',
      );
    });

    test('unknown name-table states are empty, never a successful enum', () {
      expect(wbModeTable.nameOf(16), '');
      expect(exposureModeTable.nameOf(99), '');
      expect(stillSizeTable.nameOf(99, 99), '');
      expect(movieSizeTable.lookup('unknown'), isNull);
      expect(wbModeTable.valueOf('MULTIAUTO'), 1);
      expect(effectWrite(0), (imageSettings: 0, effect: 0));
      expect(effectWrite(2), (imageSettings: 0, effect: 2));
      expect(effectWrite(3), (imageSettings: 3, effect: 0));
      expect(storageFormatName(0), 'dng');
      expect(storageFormatName(1), 'jpegdng');
    });

    // research/protocol/gr2-http-api.md §5: the props writer compares the
    // battery level, picture size, exposure mode, drive, sequence and focus
    // on their low byte.
    test('props fields read their settings on the low byte', () {
      int index({int mode = 2, int drive = 0, int sequence = 0}) =>
          shootModeIndex(
            shootingMode: mode,
            contMode: drive,
            shootingSequence: sequence,
          );
      expect(index(mode: 0x100 | ExposureMode.movie), 5);
      expect(index(sequence: 0x102), 1);
      expect(index(drive: 0x100 | ContMode.continuous), 3);
      expect(storageFormatIndex(0x101), 2);
      expect(storageFormatIndex(0x100), 1);
      expect(focusModeName(0x101), 'MF');
      expect(batteryPercent(0x101), 30);
      expect(
        svListValues(
          shootingMode: 0x100 | ExposureMode.shutterAperturePriority,
        ),
        svValuesTav,
      );
      expect(
        avParameterText(
          shootingMode: 0x100 | ExposureMode.aperturePriority,
          locked: false,
          programShift: false,
          av: 192,
          avEval: 0,
        ),
        '4.0',
      );
      expect(
        tvParameterText(
          shootingMode: 0x100 | ExposureMode.manual,
          locked: false,
          programShift: false,
          tv: 96,
          tvEval: 0,
        ),
        isNotEmpty,
      );
    });
  });
}
