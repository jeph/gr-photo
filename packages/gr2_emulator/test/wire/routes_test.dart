import 'dart:convert';
import 'dart:io';

import 'package:gr2_emulator/src/wire/parameters.dart';
import 'package:gr2_emulator/src/wire/routes.dart';
import 'package:test/test.dart';

void main() {
  final cases = jsonDecode(
    File('test/wire/fixtures/routes.json').readAsStringSync(),
  ) as List<dynamic>;
  test('complete ordered route table matches firmware protocol inventory', () {
    expect(wireRoutes.length, 52);
    for (final value in cases) {
      final row = value as Map<String, dynamic>;
      final route = wireRoutes[row['id'] as int];
      expect('${route.method} ${route.path}', row['route']);
      expect(route.group, row['group']);
      expect(route.mask, row['mask'], reason: row['route'] as String);
      // `/v1/apis` omits row 51 (`/_gr/shell`), so only the listed rows
      // carry parameter names (`FUN_a02bc950`).
      if (route.id != 51) expect(parameterNames(route), row['params']);
      final path = route.path
          .replaceAll('{dir}', '100RICOH')
          .replaceAll('{file}', 'R0010001.JPG')
          .replaceAll('{idx}', '42');
      expect(matchRoute(route.method, '$path?unknown=1'), same(route));
    }
  });
  test('exact paths fold ASCII case but pattern literals do not', () {
    expect(matchRoute('GET', '/V1/PROPS')?.mask, 0x8777);
    expect(matchRoute('GET', '/V1/PHOTOS/100ricoh/r0010001.jpg/info')?.id, 8);
    expect(matchRoute('GET', '/v1/photos/1/INFO'), isNull);
    expect(matchRoute('GET', '/V1/PHOTOS/LATEST/INFO')?.id, 9);
    expect(matchRoute('get', '/v1/props'), isNull);
  });
  test('photo patterns do not URL decode or normalize separators', () {
    expect(matchRoute('GET', '/v1/photos/100RICOH%2FR0010001.JPG'), isNull);
    expect(matchRoute('GET', '/v1/photos/100RICOH//R0010001.JPG'), isNull);
    expect(matchRoute('GET', '/v1/photos/0000')?.id, 3);
    expect(matchRoute('GET', '/v1/photos/10000'), isNull);
    expect(matchRoute('GET', '/v1/photos/099RICOH')?.id, 2);
    expect(matchRoute('GET', '/v1/photos/100RICOH/R0010001.XYZ')?.id, 4);
    expect(matchRoute('GET', '/v1/props\x00ignored')?.id, 11);
    expect(matchRoute('PUT', '/v1/params/lens'), isNull);
    expect(matchRoute('OPTIONS', '/v1/ping'), isNull);
  });
  test('pattern fragment copies only the selected photo identity', () {
    const uri = '/v1/photos/100RICOH/R0010001.JPG/info?size=thumb';
    final route = matchRoute('GET', uri)!;
    expect(parseParameters(route, uri).pathFragment, '100RICOH/R0010001.JPG');
    expect(
      matchRoute('GET', '/v1/photos/latest')!.fragment('/v1/photos/latest'),
      '',
    );
  });
}
