import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:gr_fake_camera/gr_fake_camera.dart';
import 'package:test/test.dart';

import 'remote_support.dart';

/// Runs `bin/virtual_camera.dart` as its users do. Tests run in the
/// package's directory.
void main() {
  Future<ProcessResult> run(List<String> arguments) => Process.run(
    Platform.resolvedExecutable,
    ['bin/virtual_camera.dart', ...arguments],
  );

  test('says when it is ready, serves a phone and stops on SIGTERM', () async {
    final process = await Process.start(Platform.resolvedExecutable, [
      'bin/virtual_camera.dart',
      for (final port in ['--port', '--http-port', '--control-port']) ...[
        port,
        '0',
      ],
      '--model',
      'RICOH GR IIIx',
      '--serial',
      '7654321',
      '--off',
    ]);
    addTearDown(process.kill);
    unawaited(process.stderr.drain<void>());
    final lines = process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .asBroadcastStream();
    final ready = RegExp(
      r'^virtual camera ready: link=(\d+) http=(\d+) control=(\d+)$',
    );
    final line = await lines
        .firstWhere(ready.hasMatch)
        .timeout(const Duration(seconds: 30));
    final [link, http, control] = [
      for (var i = 1; i <= 3; i++) int.parse(ready.firstMatch(line)!.group(i)!),
    ];

    final phone = await RemoteFakeCamera.connect(
      Uri.parse('ws://127.0.0.1:$link'),
    );
    addTearDown(phone.close);
    expect(phone.httpClient('', null).port, http);
    expect(await httpAnswers(http), isFalse);
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final request = await client.get('127.0.0.1', control, '/state');
    final state = jsonDecode(await utf8.decodeStream(await request.close()));
    expect(
      state,
      allOf(
        containsPair('powered', false),
        containsPair('clientConnected', true),
      ),
    );

    // Another serial number is another camera to the app.
    final advert = await phone.transport.scan().first;
    expect(advert.deviceId, '00:00:5E:00:53:63');
    expect(advert.name, 'GR_H005363');

    process.kill();
    expect(await process.exitCode.timeout(const Duration(seconds: 10)), 0);
  }, testOn: 'posix');

  for (final (arguments, message) in [
    (['--model', 'RICOH GR II'], 'gr2_emulator'),
    (['--model', 'PENTAX'], '--model must be one of'),
    (['--port', '70000'], '--port must be'),
    (['--nonsense'], 'nonsense'),
  ]) {
    test('${arguments.join(' ')}: usage and exit code 64', () async {
      final result = await run(arguments);
      expect(result.exitCode, 64);
      expect(result.stderr, allOf(contains(message), contains('--http-port')));
      expect(result.stdout, isEmpty);
    });
  }
}
