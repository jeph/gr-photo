import 'dart:convert';
import 'dart:io';

import 'package:gr2_emulator/src/wire/replies.dart';
import 'package:gr2_emulator/src/wire/wire_options.dart';
import 'package:test/test.dart';

// Retained t5 oracle outputs: ARM writers with synthetic property and RTC
// hooks. The fixture records those supplied values, not hardware defaults.
void main() {
  final cases = jsonDecode(
    File('test/wire/fixtures/replies.json').readAsStringSync(),
  ) as List<dynamic>;
  for (final value in cases) {
    final row = value as Map<String, dynamic>;
    test(row['name'] as String, () {
      final snapshot = _snapshot(row['snapshot'] as Map<String, dynamic>);
      final mask = row['mask'] as int;
      if (mask & ~0x8777 != 0) {
        // Our boundary rejects unsupported bits instead of silently ignoring
        // them as the firmware does; no public route uses these bits.
        expect(() => propsReply(mask, snapshot), throwsArgumentError);
        return;
      }
      final text = row['kind'] == 'state'
          ? propsReply(mask, snapshot)
          : pingReply(snapshot);
      expect(text, row['text']);
    });
  }
  final misc = jsonDecode(
    File('test/wire/fixtures/misc.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  test('discovery bytes preserve trailing comma', () {
    expect(apisReply(), misc['apis']);
    expect(() => jsonDecode(apisReply()), throwsFormatException);
  });
  test('every sent change line matches its retained ARM output', () {
    for (final entry in (misc['changes'] as Map<String, dynamic>).entries) {
      final code = int.parse(entry.key);
      if (entry.value == '') {
        expect(() => changeLine(code), throwsArgumentError);
      } else {
        expect(changeLine(code), entry.value);
      }
    }
    expect(() => changeLine(11), throwsArgumentError);
  });
  test('fixed status replies are not builder replies', () {
    const messages = <int, String>{
      200: 'OK',
      400: 'Bad Request',
      406: 'Not Acceptable',
      412: 'Precondition Failed',
    };
    for (final entry in messages.entries) {
      expect(
        fixedReply(entry.key),
        '{"errCode": ${entry.key},"errMsg": "${entry.value}"}\n',
      );
    }
    expect(() => fixedReply(201), throwsArgumentError);
  });
  test('list envelopes, pair flattening and grouping are exact', () {
    final rows = [
      _row(100, 1, 1),
      _row(100, 2, 5),
      _row(100, 3, 16),
      _row(101, 4, 4),
    ];
    expect(
      photosReply(rows),
      '{\n"errCode": 200,\n"errMsg": "OK",\n"dirs":\n[\n'
      '{\n"name":"100RICOH",\n'
      '"files":["R0010001.JPG",'
      '"R0010002.JPG","R0010002.DNG","R0010003.MOV"]\n},\n'
      '{\n"name":"101RICOH",\n"files":["R0010004.DNG"]\n}\n]\n}',
    );
    expect(
      photosReply(const []),
      '{\n"errCode": 200,\n"errMsg": "OK",\n"dirs":\n[\n]\n}',
    );
  });
  test(
    'photo info orders values, keeps long-exposure sign, omits movie data',
    () {
      const info = WirePhotoInfo(
        directory: '100RICOH',
        file: 'R0010001.JPG',
        movie: false,
        av: '2.8',
        sv: '100',
        shutterNumber: 2500,
        xv: '0.0',
        orientation: 1,
        aspectRatio: '3:2',
        cameraModel: 'GR II',
        latlng: '',
        datetime: '2016-06-28T12:34:56',
      );
      expect(
        infoReply(info),
        '{\n"errCode" : 200,\n"errMsg" : "OK",\n"captured" : true,\n'
        '"dir" : "100RICOH",\n"file" : "R0010001.JPG",\n"av" : "2.8",\n'
        '"sv" : "100",\n"tv" : "1.250",\n"xv" : "0.0",\n'
        '"orientation" : 1,\n"aspectRatio" : "3:2",\n'
        '"cameraModel" : "GR II",\n"latlng" : "",\n'
        '"datetime" : "2016-06-28T12:34:56"\n}',
      );
      // FUN_a02bd418 (gr2-http-api.md §6.5): a positive number not
      // divisible by 10 is 10/n s, printed `10.%d` (10/25 is 0.4 s).
      expect(infoTvText(13), '10.13');
      expect(infoTvText(25), '10.25');
      expect(infoTvText(-300), '-30.1');
      expect(infoTvText(-13), '-13.10');
      expect(infoTvText(0), '0.1');
      expect(
        infoTvText(
          -300,
          options: const WireOptions(infoTvKeepsMinusSign: false),
        ),
        '30.1',
      );
      expect(
        infoReply(
          const WirePhotoInfo(
            directory: '100RICOH',
            file: 'R0010001.MOV',
            movie: true,
            av: '',
            sv: '',
            shutterNumber: 0,
            xv: '',
            orientation: 0,
            aspectRatio: '',
            cameraModel: '',
            latlng: '',
            datetime: '',
          ),
        ),
        '{\n"errCode" : 200,\n"errMsg" : "OK",\n"captured" : true,\n'
        '"dir" : "100RICOH",\n"file" : "R0010001.MOV"\n}',
      );
    },
  );
  test('missing properties cannot masquerade as successful state', () {
    final snapshot = _snapshot(
      (cases.first as Map<String, dynamic>)['snapshot'] as Map<String, dynamic>,
    );
    expect(() => snapshot.property(0x123456), throwsStateError);
  });
}

WirePhotoRow _row(int directory, int number, int images) => WirePhotoRow(
  directory: directory,
  suffix: 'RICOH',
  prefix: 'R001',
  number: number,
  images: images,
);

WireSnapshot _snapshot(Map<String, dynamic> row) => WireSnapshot(
  properties: (row['properties'] as Map<String, dynamic>).map(
    (key, value) => MapEntry(int.parse(key), value as int),
  ),
  model: row['model'] as String,
  firmwareVersion: row['firmwareVersion'] as int,
  macAddress: (row['macAddress'] as List<dynamic>).cast<int>(),
  serialNumber: row['serialNumber'] as int,
  ssid: row['ssid'] as String,
  key: row['key'] as String,
  channel: row['channel'] as int,
  datetime: row['datetime'] as String,
  captured: row['captured'] as bool,
);
