import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gr_camera/gr_camera.dart';

import 'saved_files.dart';

void main() {
  test('the log goes on in the newest debug-log/trace-*.jsonl, one JSON '
      'object a line', () async {
    final files = await SavedFiles.create();
    const seventh = '{"kind":"seventh"}\n';
    const eighth = '{"kind":"eighth"}\n';
    await files.writeJson('data/settings.json', {'debugLogging': true});
    await files.writeText('data/debug-log/trace-000007.jsonl', seventh);
    await files.writeText('data/debug-log/trace-000008.jsonl', eighth);
    await files.writeText('data/debug-log/notes.txt', 'not a log file');

    final app = await files.start();
    final log = app.models.debugLog;
    expect(log.available, isTrue);
    expect(log.enabled, isTrue);
    await log.flush();
    final before = await files
        .file('data/debug-log/trace-000008.jsonl')
        .readAsString();
    expect(before, startsWith(eighth));
    expect(log.sizeBytes, seventh.length + before.length);

    // What the camera layer hands over goes to the log.
    app.models.services.trace(
      TraceEvent(
        channel: TraceChannel.ble,
        direction: TraceDirection.inbound,
        kind: 'notify',
        time: DateTime.utc(2026, 11, 8, 10),
        fields: const {'uuid': 'made-up'},
      ),
    );
    log.recordPrint('hello');
    await log.flush();

    final after = await files
        .file('data/debug-log/trace-000008.jsonl')
        .readAsString();
    final [event, print as Map<String, Object?>] = [
      for (final line in const LineSplitter().convert(
        after.substring(before.length),
      ))
        jsonDecode(line),
    ];
    expect(event, {
      'time': '2026-11-08T10:00:00.000Z',
      'channel': 'ble',
      'direction': 'inbound',
      'kind': 'notify',
      'fields': {'uuid': 'made-up'},
    });
    expect(DateTime.parse(print['time']! as String).isUtc, isTrue);
    expect(print..remove('time'), {
      'channel': 'app',
      'direction': 'internal',
      'kind': 'print',
      'fields': {'message': 'hello'},
    });
    expect(
      files.contents().keys.where((path) => path.startsWith('data/debug-log')),
      unorderedEquals([
        'data/debug-log/notes.txt',
        'data/debug-log/trace-000007.jsonl',
        'data/debug-log/trace-000008.jsonl',
      ]),
    );
  });
}
