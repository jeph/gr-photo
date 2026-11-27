import 'dart:convert';
import 'dart:io';

import 'package:gr2_emulator/src/wire/exposure_values.dart';
import 'package:gr2_emulator/src/wire/json_writer.dart';
import 'package:test/test.dart';

// Protocol-only synthetic fixtures from the retained Unicorn oracle's
// t3-format-* and t4-* cases. ARM formatters and WebJSON ran unchanged;
// locale pointers and storage allocation were supplied by the harness.
// These are instruction-run observations, not camera hardware captures.
void main() {
  final fixtures = jsonDecode(
    File('test/wire/fixtures/primitives.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  for (final entry in fixtures.entries) {
    final fixture = entry.value as Map<String, dynamic>;
    final input = fixture['input'] as Map<String, dynamic>;
    final output = fixture['output'] as Map<String, dynamic>;
    if (entry.key.startsWith('t3-')) {
      final format = switch (input['kind']) {
        'av' => avNumberText,
        'tv' => tvNumberText,
        'sv' => svNumberText,
        'xv' => xvNumberText,
        _ => throw StateError('Unknown fixture formatter'),
      };
      for (final result in output['results'] as List<dynamic>) {
        final row = result as Map<String, dynamic>;
        test('${entry.key} ${row['value']}', () {
          final expected = row['output'] as Map<String, dynamic>;
          expect(format(row['value'] as int), expected['text']);
        });
      }
    } else {
      test(entry.key, () {
        final object = (input['code'] ?? 200) == 200
            ? WireJsonObject.ok()
            : WireJsonObject();
        _members(object, input['ops'] as List<dynamic>? ?? []);
        final text = object.serialize();
        expect(text, output['text']);
        expect(latin1.encode(text).length, output['length']);
      });
    }
  }
}

void _members(WireJsonObject object, List<dynamic> ops) {
  for (final value in ops) {
    final op = value as Map<String, dynamic>;
    final name = op['name'] as String;
    switch (op['op']) {
      case 'string':
        object.addString(name, op['value'] as String);
      case 'int':
        object.addInt(name, op['value'] as int);
      case 'bool':
        object.addBool(name, value: op['value'] as bool);
      case 'array':
        object.addArray(name, _array(op['items'] as List<dynamic>));
      default:
        throw StateError('Unknown fixture operation ${op['op']}');
    }
  }
}

WireJsonArray _array(List<dynamic> items) {
  final array = WireJsonArray();
  for (final item in items) {
    switch (item) {
      case final Map<String, dynamic> value:
        final nested = WireJsonObject();
        _members(nested, value['members'] as List<dynamic>);
        array.addObject(nested);
      case final int value:
        array.addInt(value);
      case final String value:
        array.addString(value);
      default:
        throw StateError('Unknown fixture array value $item');
    }
  }
  return array;
}
