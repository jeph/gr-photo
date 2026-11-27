import 'dart:convert';
import 'dart:io';

import 'package:gr2_emulator/src/wire/gps_parameters.dart';
import 'package:gr2_emulator/src/wire/parameters.dart';
import 'package:gr2_emulator/src/wire/routes.dart';
import 'package:test/test.dart';

// Synthetic t2 and t1 GPS oracle observations. The real ARM parsers ran;
// property/OS hooks did not validate or normalize their inputs.
void main() {
  final cases = jsonDecode(
    File('test/wire/fixtures/parameters.json').readAsStringSync(),
  ) as List<dynamic>;
  for (final value in cases) {
    final row = value as Map<String, dynamic>;
    test(row['name'] as String, () {
      final route = wireRoutes[row['route'] as int];
      final raw = row['params'] as String?;
      final uri =
          _path(route.path) +
          (route.method == 'GET' && raw != null ? '?$raw' : '');
      WireParameters parse() => parseParameters(route, uri, body: raw ?? '');
      if (!(row['accepted'] as bool)) {
        expect(parse, throwsFormatException);
      } else {
        final parsed = parse();
        expect(parsed.flags, row['flags']);
        for (final field in (row['numbers'] as Map<String, dynamic>).entries) {
          expect(parsed.integer(field.key), field.value, reason: field.key);
        }
      }
    });
  }
  final gpsCases = jsonDecode(
    File('test/wire/fixtures/gps.json').readAsStringSync(),
  ) as List<dynamic>;
  for (final value in gpsCases) {
    final row = value as Map<String, dynamic>;
    test(row['name'] as String, () {
      final gps = WireGps();
      final text = row['text'] as String;
      void parse() {
        switch (row['kind']) {
          case 'latlng':
            gps.parseLatLng(text);
          case 'gpgga':
            gps.parseGpgga(text);
          case 'gprmc':
            gps.parseGprmc(text);
          default:
            throw StateError('Unknown GPS fixture');
        }
      }

      if (!(row['accepted'] as bool)) {
        expect(parse, throwsFormatException);
        return;
      }
      parse();
      final record = row['record'] as Map<String, dynamic>;
      expect(gps.latitudeDegrees, record['lat_degrees']);
      expect(gps.longitudeDegrees, record['lng_degrees']);
      expect(gps.latitudeFraction, record['lat_fraction_x100']);
      expect(gps.longitudeFraction, record['lng_fraction_x100']);
      final properties = row['properties'] as Map<String, dynamic>;
      for (final pair in [
        ('WEB_GPS_LATITUDE', gps.latitude),
        ('WEB_GPS_LONGITUDE', gps.longitude),
      ]) {
        final packed = properties[pair.$1] as Map<String, dynamic>;
        expect(pair.$2, int.parse(packed['word'] as String));
      }
    });
  }
  // FUN_a02bf302 (GPGGA altitude) and FUN_a02bf47c (GPRMC speed and course)
  // return -1 when the splitter FUN_a02bf0f0 fails, so a whole part of ten
  // or more bytes refuses the request (research/protocol/gr2-http-api.md
  // §7.2) even though the emulator stores none of the three values.
  group('GPS numbers checked only for refusal', () {
    String gpgga(String altitude) =>
        '\$GPGGA,123519,4807.038,N,01131.000,E,1,08,0.9,$altitude,M,46.9,M,,';
    String gprmc(String speed, String course) =>
        r'$GPRMC,123519,A,4807.038,N,01131.000,E,'
        '$speed,$course,230394,003.1,W,';
    test('a GPGGA altitude', () {
      expect(() => WireGps().parseGpgga(gpgga('545.4')), returnsNormally);
      expect(
        () => WireGps().parseGpgga(gpgga('1234567890.4')),
        throwsFormatException,
      );
    });
    test('a GPRMC speed', () {
      expect(() => WireGps().parseGprmc(gprmc('022.4', '')), returnsNormally);
      expect(
        () => WireGps().parseGprmc(gprmc('1234567890.4', '')),
        throwsFormatException,
      );
    });
    test('a GPRMC course', () {
      expect(() => WireGps().parseGprmc(gprmc('', '084.4')), returnsNormally);
      expect(
        () => WireGps().parseGprmc(gprmc('', '1234567890.4')),
        throwsFormatException,
      );
    });
  });
  // The device parser's Wi-Fi checks (research/protocol/gr2-http-api.md
  // §7.2, gr2-connection.md §2.2): `ssid` 1 to 32 characters, `key` 8 to
  // 63, both from A-Z, a-z, 0-9 and `_`; `channel` 0 to 11.
  group('Wi-Fi settings bounds', () {
    final route = matchRoute('PUT', '/v1/params/device')!;
    WireParameters device(String body) =>
        parseParameters(route, '/v1/params/device', body: body);
    String settings({
      String ssid = 'RICOH_005301',
      String key = '5E005301',
      String channel = '6',
    }) => 'channel=$channel&ssid=$ssid&key=$key';

    test('ssid', () {
      expect(device(settings(ssid: 'A')).string('ssid'), 'A');
      expect(device(settings(ssid: 'S' * 32)).string('ssid'), 'S' * 32);
      expect(() => device(settings(ssid: '')), throwsFormatException);
      for (final ssid in ['A-B', 'A.B', 'A~B']) {
        expect(() => device(settings(ssid: ssid)), throwsFormatException);
      }
      expect(() => device(settings(ssid: 'S' * 33)), throwsFormatException);
    });
    test('key', () {
      expect(device(settings(key: 'K' * 8)).string('key'), 'K' * 8);
      expect(device(settings(key: 'K' * 63)).string('key'), 'K' * 63);
      expect(() => device(settings(key: 'K' * 7)), throwsFormatException);
      for (final key in ['KKKKKKK-', 'KKKKKKK.', 'KKKKKKK~']) {
        expect(() => device(settings(key: key)), throwsFormatException);
      }
      expect(() => device(settings(key: 'K' * 64)), throwsFormatException);
    });
    test('channel', () {
      expect(device(settings(channel: '0')).integer('channel'), 0);
      expect(device(settings(channel: '11')).integer('channel'), 11);
      expect(() => device(settings(channel: '12')), throwsFormatException);
      expect(() => device(settings(channel: '-1')), throwsFormatException);
    });
    // gr2-http-api.md §7.2: one or two of the three are still validated
    // and refuse the request, but write nothing when valid.
    test('a partial set is validated but not written', () {
      const position = 'latlng=35.1234,139.5678';
      for (final partial in ['ssid=A-B', 'key=SHORT', 'channel=12']) {
        expect(
          () => device('$partial&$position'),
          throwsFormatException,
          reason: partial,
        );
      }
      final valid = device('ssid=AB&channel=6&$position');
      expect(valid.flags & 1, 0);
      expect(valid.flags & 2, 2);
    });
  });
  test('methods select raw query versus body without form decoding', () {
    final put = matchRoute('PUT', '/v1/params/camera')!;
    expect(
      parseParameters(
        put,
        '/v1/params/camera?av=bogus',
        body: 'xv=+0.3',
      ).integer('xv'),
      16,
    );
    expect(
      () => parseParameters(put, put.path, body: 'xv=%2B0.3'),
      throwsFormatException,
    );
    final get = matchRoute('GET', '/v1/ping')!;
    expect(
      parseParameters(
        get,
        '/v1/ping?INFO=1&info=2',
        body: 'info=bogus',
      ).integer('info'),
      1,
    );
  });
  test('numeric comma check runs before signed strtol', () {
    expect(() => parseWireInteger('12,3', 0, 100), throwsFormatException);
    expect(parseWireInteger('+12,3', 0, 100), 12);
    expect(parseWireInteger(' -5tail', -10, 10), -5);
    expect(parseWireInteger('nonnumeric', 0, 10), 0);
  });
  test('GPS ranges are not validated by the device route', () {
    final route = matchRoute('PUT', '/v1/params/device')!;
    final result = parseParameters(
      route,
      route.path,
      body: 'latlng=95.123456,200.12345',
    );
    expect(result.flags, 0x04000002);
    expect((result.values['gps']! as WireGps).latitudeDegrees, 95);
  });
  test('comment truncates only after printable validation', () {
    final route = matchRoute('PUT', '/v1/params/device')!;
    expect(
      parseParameters(
        route,
        route.path,
        body: 'comment=${'a' * 511}',
      ).string('comment'),
      'a' * 255,
    );
    expect(
      parseParameters(
        route,
        route.path,
        body: 'comment=${'a' * 255}\n',
      ).string('comment'),
      'a' * 255,
    );
    expect(
      () => parseParameters(route, route.path, body: 'comment=${'a' * 254}\n'),
      throwsFormatException,
    );
  });
  test('datetime is the exact shape, years 2015 to 2127 and a valid time', () {
    // research/protocol/gr2-http-api.md §7.2.
    final route = matchRoute('PUT', '/v1/params/device')!;
    String datetime(String text) => parseParameters(
      route,
      route.path,
      body: 'datetime=$text',
    ).string('datetime');
    for (final text in [
      '2015-01-01T00:00:00',
      '2127-12-31T23:59:59',
      // The day is not checked against the month.
      '2026-02-31T12:00:00',
    ]) {
      expect(datetime(text), text);
    }
    for (final text in [
      '2014-12-31T23:59:59',
      '2128-01-01T00:00:00',
      '2026-00-01T00:00:00',
      '2026-13-01T00:00:00',
      '2026-01-00T00:00:00',
      '2026-01-32T00:00:00',
      '2026-01-01T24:00:00',
      '2026-01-01T00:60:00',
      '2026-01-01T00:00:60',
      '2026-1-01T00:00:00',
      '2026-01-01 00:00:00',
      '2026-01-01T00:00:000',
      '2026-01-01T00:-5:00',
      '2026-01-01T00:00:+5',
    ]) {
      expect(() => datetime(text), throwsFormatException, reason: text);
    }
  });
  test('a position takes digits only before the comma, up to 100', () {
    // research/protocol/gr2-http-api.md §8.1.
    final route = matchRoute('POST', '/v1/lens/focus/lock')!;
    int position(String text) =>
        parseParameters(route, route.path, body: 'pos=$text').integer('pos');
    expect(position('0,100'), 100 << 16);
    expect(position('100,0'), 100);
    // The firmware takes 3 to 7 characters (0xa02bc064-0xa02bc070), so the
    // corner GR Photo sends for a tap at the frame's edge is accepted.
    expect(position('100,100'), 100 << 16 | 100);
    expect(position('0,0'), 0);
    for (final text in [
      ',5',
      '0100,100',
      '5a,50',
      '+5,50',
      '101,50',
      '50',
      '50,101',
      '50,-1',
      '5,5,5',
    ]) {
      expect(() => position(text), throwsFormatException, reason: text);
    }
  });

  test('after and maxfps refuse values below their lower limits', () {
    // research/protocol/gr2-http-api.md §3.3: `after` takes folders 100 to
    // 999 and files 1 to 9999 (0xa02bc306-0xa02bc340); §8.5: `maxfps`
    // takes 0 to 240 (FUN_a02bca2e).
    final photos = matchRoute('GET', '/v1/photos')!;
    int after(String text) =>
        parseParameters(photos, '/v1/photos?after=$text').integer('after');
    expect(after('100RICOH/R0010001.JPG'), 100 << 16 | 1);
    expect(after('999RICOH/R0019999.JPG'), 999 << 16 | 9999);
    for (final text in ['099RICOH/R0010001.JPG', '100RICOH/R0010000.JPG']) {
      expect(() => after(text), throwsFormatException, reason: text);
    }
    final live = matchRoute('GET', '/v1/liveview')!;
    int maxfps(String text) =>
        parseParameters(live, '/v1/liveview?maxfps=$text').integer('maxfps');
    expect(maxfps('0'), 0);
    expect(maxfps('240'), 240);
    for (final text in ['-1', '241']) {
      expect(() => maxfps(text), throwsFormatException, reason: text);
    }
  });
}

String _path(String path) => path
    .replaceAll('{dir}', '100RICOH')
    .replaceAll('{file}', 'R0010001.JPG')
    .replaceAll('{idx}', '1');
