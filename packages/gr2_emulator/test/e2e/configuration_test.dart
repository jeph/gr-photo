import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:gr2_emulator/gr2_emulator.dart';
import 'package:gr2_emulator/src/control/configuration.dart';
import 'package:gr2_emulator/src/media/jpeg_check.dart';
import 'package:test/test.dart';

import '../media/support/baseline_decoder.dart';
import 'e2e_support.dart';

/// Parses [arguments], with [config] written to a temporary `--config`.
Gr2CommandConfiguration _parse(
  List<String> arguments, {
  Map<String, Object?>? config,
}) {
  final extra = <String>[];
  if (config != null) {
    final directory = Directory.systemTemp.createTempSync('gr2-config-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final file = File('${directory.path}/config.json')
      ..writeAsStringSync(jsonEncode(config));
    extra.addAll(['--config', file.path]);
  }
  return Gr2CommandConfiguration.fromArguments(
    gr2ArgumentParser().parse([...arguments, ...extra]),
  );
}

Matcher _formatError(String message) => throwsA(
  isA<FormatException>().having((e) => e.message, 'message', message),
);

void main() {
  for (final (name, httpd, strict, host, status) in [
    ('omitted', <String, Object?>{}, false, 'fixture.example', 400),
    (
      'explicit null',
      <String, Object?>{'acceptedHosts': null},
      false,
      'fixture.example',
      200,
    ),
    (
      'explicit list',
      <String, Object?>{
        'acceptedHosts': ['fixture.example'],
      },
      false,
      'fixture.example',
      200,
    ),
    (
      'mixed-case list',
      <String, Object?>{
        'acceptedHosts': ['Fixture.Example'],
      },
      false,
      'fixture.example:8080',
      200,
    ),
    (
      'nonmatching list',
      <String, Object?>{
        'acceptedHosts': ['fixture.example'],
      },
      false,
      'other.example',
      400,
    ),
    (
      'strict override rejects custom host',
      <String, Object?>{'acceptedHosts': null},
      true,
      'fixture.example',
      400,
    ),
    (
      'strict override accepts camera host',
      <String, Object?>{'acceptedHosts': null},
      true,
      '192.168.0.1',
      200,
    ),
    // gr2-emulator.md §1: without --strict-host the defaults admit the
    // host names a local GR Photo uses, the Android emulator's included.
    ('default localhost', <String, Object?>{}, false, 'localhost', 200),
    (
      'default Android emulator host',
      <String, Object?>{},
      false,
      '10.0.2.2:8080',
      200,
    ),
  ]) {
    test('configured Host admission: $name', () async {
      final config = _parse(
        ['--port', '0', '--pictures', '0', if (strict) '--strict-host'],
        config: {
          'httpd': httpd,
          'camera': {'accessPointStartDurationMs': 0, 'mountDurationMs': 0},
        },
      );
      final emulator = Gr2Emulator(options: config.emulator);
      addTearDown(emulator.close);
      await emulator.start();
      final client = HttpClient();
      try {
        final request = await client.getUrl(
          Uri.parse('http://127.0.0.1:${emulator.port}/v1/ping'),
        );
        request.headers.set(HttpHeaders.hostHeader, host);
        final response = await request.close();
        expect(response.statusCode, status);
        final body = await utf8.decodeStream(response);
        if (status == 200) {
          expect((jsonDecode(body) as Map<String, dynamic>)['errCode'], 200);
        }
      } finally {
        client.close(force: true);
      }
    });
  }

  for (final (strict, status) in [(false, 200), (true, 400)]) {
    test('IPv6 loopback bind with default Host (strict: $strict)', () async {
      final config = _parse([
        '--bind',
        '::1',
        '--port',
        '0',
        '--pictures',
        '0',
        if (strict) '--strict-host',
      ]);
      final emulator = Gr2Emulator(options: config.emulator);
      addTearDown(emulator.close);
      await emulator.start();
      final client = HttpClient();
      try {
        final request = await client.getUrl(
          Uri.parse('http://[::1]:${emulator.port}/v1/ping'),
        );
        final response = await request.close();
        await response.drain<void>();
        expect(response.statusCode, status);
      } finally {
        client.close(force: true);
      }
    });
  }

  test(
    'expanded IPv6 loopback bind advertises a URL Dart clients reach',
    () async {
      final process = await startExecutable([
        '--bind',
        '0:0:0:0:0:0:0:1',
        '--port',
        '0',
        '--control-port',
        '0',
        '--pictures',
        '0',
        '--quiet',
      ]);
      addTearDown(() => process.kill(ProcessSignal.sigkill));
      final errors = utf8.decodeStream(process.stderr);
      final lines = StreamIterator(
        process.stdout.transform(utf8.decoder).transform(const LineSplitter()),
      );
      addTearDown(lines.cancel);
      String? url;
      while (await lines.moveNext().timeout(const Duration(seconds: 15))) {
        const prefix = 'Host/iOS simulator: ';
        if (lines.current.startsWith(prefix)) {
          url = lines.current.substring(prefix.length);
          break;
        }
      }
      expect(url, matches(RegExp(r'^http://\[::1\]:\d+$')));
      final client = HttpClient();
      try {
        final response = await (await client.getUrl(Uri.parse('$url/v1/ping')))
            .close();
        await response.drain<void>();
        expect(response.statusCode, 200);
      } finally {
        client.close(force: true);
      }
      process.kill(ProcessSignal.sigint);
      expect(await process.exitCode.timeout(const Duration(seconds: 10)), 0);
      expect(await errors, isEmpty);
    },
  );

  test('every configuration key reaches the option it names', () {
    final options = _parse(
      [],
      config: {
        'camera': {
          'focusDurationMs': 2,
          'shutterLagMs': 3,
          'exposureDurationMs': 4,
          'storeDurationMs': 5,
          'releaseOnFocusFailure': false,
          'releaseCommandFocuses': false,
          'focusLockHoldMs': 6,
          'continuousIntervalMs': 7,
          'movieScreenIsMovieMode': true,
          'releaseWhileRecordingStops': false,
          'storageEventPerFile': true,
          'meteredAv': 9,
          'meteredTv': -10,
          'mountDurationMs': 11,
          'jpegFrameBytes': 12,
          'dngFrameBytes': 13,
          'movieBytesPerSecond': 14,
          'accessPointStartDurationMs': 15,
          'accessPointStopDurationMs': 16,
        },
        'httpd': {
          'maxConnections': 21,
          'backlog': 22,
          'requestBufferSize': 4096,
          'maxValueLength': 23,
          'maxBodyLength': 24,
          'maxApiUriLength': 25,
          'maxPathLength': 26,
          'firstByteTimeoutMs': 27,
          'idleTimeoutMs': 28,
          'busyTimeoutMs': 29,
          'clockTickMs': 31,
          'mediaPieceSize': 32,
          'acceptedHosts': ['Fixture.EXAMPLE'],
          'whenFull': 'refuse',
          'stalledSendTimeoutMs': 34,
          'closeLingerMs': 35,
        },
        'media': {
          'viewLongEdge': 41,
          'dngPreviewLongEdge': 42,
          'movieViewLongEdge': 43,
          'thumbnailWidth': 44,
          'thumbnailHeight': 45,
          'quality': 46,
          'subsampling': 's444',
          'fullSizeDivisor': 47,
        },
        'webApi': {
          'liveViewWidth': 51,
          'liveViewHeight': 52,
          'framePeriodMs': 53,
          'liveViewFrames': false,
          'liveViewFrameLimit': 54,
          'finishAnswerBeforePowerOff': false,
          'wire': {'infoTvKeepsMinusSign': false},
        },
      },
    ).emulator;
    Duration ms(int value) => Duration(milliseconds: value);
    final camera = options.camera;
    expect(
      [
        camera.focusDuration,
        camera.shutterLag,
        camera.exposureDuration,
        camera.storeDuration,
        camera.releaseOnFocusFailure,
        camera.releaseCommandFocuses,
        camera.focusLockHold,
        camera.continuousInterval,
        camera.movieScreenIsMovieMode,
        camera.releaseWhileRecordingStops,
        camera.storageEventPerFile,
        camera.meteredAv,
        camera.meteredTv,
        camera.mountDuration,
        camera.jpegFrameBytes,
        camera.dngFrameBytes,
        camera.movieBytesPerSecond,
        camera.accessPointStartDuration,
        camera.accessPointStopDuration,
      ],
      [
        ms(2),
        ms(3),
        ms(4),
        ms(5),
        false,
        false,
        ms(6),
        ms(7),
        true,
        false,
        true,
        9,
        -10,
        ms(11),
        12,
        13,
        14,
        ms(15),
        ms(16),
      ],
    );
    final httpd = options.httpd;
    expect(
      [
        httpd.maxConnections,
        httpd.backlog,
        httpd.requestBufferSize,
        httpd.maxValueLength,
        httpd.maxBodyLength,
        httpd.maxApiUriLength,
        httpd.maxPathLength,
        httpd.firstByteTimeout,
        httpd.idleTimeout,
        httpd.busyTimeout,
        httpd.clockTick,
        httpd.mediaPieceSize,
        httpd.acceptedHosts,
        httpd.whenFull,
        httpd.stalledSendTimeout,
        httpd.closeLinger,
      ],
      [
        21,
        22,
        4096,
        23,
        24,
        25,
        26,
        ms(27),
        ms(28),
        ms(29),
        ms(31),
        32,
        ['fixture.example'],
        WhenFull.refuse,
        ms(34),
        ms(35),
      ],
    );
    final media = options.media;
    expect(
      [
        media.viewLongEdge,
        media.dngPreviewLongEdge,
        media.movieViewLongEdge,
        media.thumbnailWidth,
        media.thumbnailHeight,
        media.quality,
        media.subsampling,
        media.fullSizeDivisor,
      ],
      [41, 42, 43, 44, 45, 46, JpegSubsampling.s444, 47],
    );
    final webApi = options.webApi;
    expect(
      [
        webApi.liveViewWidth,
        webApi.liveViewHeight,
        webApi.framePeriod,
        webApi.liveViewFrames,
        webApi.liveViewFrameLimit,
        webApi.finishAnswerBeforePowerOff,
        webApi.wire.infoTvKeepsMinusSign,
        identical(webApi.media, media),
      ],
      [51, 52, ms(53), false, 54, false, false, true],
    );
  });

  test('nullable keys take null; omitted keys keep their defaults', () {
    final options = _parse(
      [],
      config: {
        'camera': {'focusLockHoldMs': null},
        'httpd': {'stalledSendTimeoutMs': null, 'acceptedHosts': null},
        'webApi': {'liveViewFrameLimit': null},
      },
    ).emulator;
    expect(options.camera.focusLockHold, isNull);
    expect(options.httpd.stalledSendTimeout, isNull);
    expect(options.httpd.acceptedHosts, isNull);
    expect(options.webApi.liveViewFrameLimit, isNull);
    final defaults = _parse([], config: {}).emulator;
    expect(defaults.httpd.idleTimeout, const Gr2HttpdOptions().idleTimeout);
    expect(
      defaults.httpd.acceptedHosts,
      const Gr2EmulatorOptions().httpd.acceptedHosts,
    );
  });

  for (final (name, config, message) in <(String, Object?, String)>[
    (
      'removed camera.autoPowerOffEnabled',
      {
        'camera': {'autoPowerOffEnabled': false},
      },
      'unknown config.camera options: autoPowerOffEnabled',
    ),
    (
      'removed camera.playbackSleepEnabled',
      {
        'camera': {'playbackSleepEnabled': false},
      },
      'unknown config.camera options: playbackSleepEnabled',
    ),
    (
      'removed camera.developmentCamera',
      {
        'camera': {'developmentCamera': true},
      },
      'unknown config.camera options: developmentCamera',
    ),
    (
      'removed webApi.console',
      {
        'webApi': {
          'console': {'audioDriverReady': true},
        },
      },
      'unknown config.webApi options: console',
    ),
    (
      'removed webApi.consoleKeysRespectLocks',
      {
        'webApi': {'consoleKeysRespectLocks': true},
      },
      'unknown config.webApi options: consoleKeysRespectLocks',
    ),
    (
      'removed webApi.consoleRecordSetupMilliseconds',
      {
        'webApi': {'consoleRecordSetupMilliseconds': 1},
      },
      'unknown config.webApi options: consoleRecordSetupMilliseconds',
    ),
    (
      'removed httpd.hostInfoOverflow',
      {
        'httpd': {'hostInfoOverflow': 'hangUp'},
      },
      'unknown config.httpd options: hostInfoOverflow',
    ),
    (
      'removed webApi.displayOverlay',
      {
        'webApi': {'displayOverlay': false},
      },
      'unknown config.webApi options: displayOverlay',
    ),
    (
      'removed httpd.sendGraceMs and filePieceSize',
      {
        'httpd': {'sendGraceMs': 1, 'filePieceSize': 1},
      },
      'unknown config.httpd options: sendGraceMs, filePieceSize',
    ),
    (
      'unknown section',
      {'radio': <String, Object?>{}},
      'unknown config '
          'options: radio',
    ),
    ('null section', {'camera': null}, 'config.camera must be an object'),
    (
      'null duration',
      {
        'httpd': {'idleTimeoutMs': null},
      },
      'config.httpd.idleTimeoutMs must be an integer in 0..2147483647',
    ),
    (
      'null integer',
      {
        'httpd': {'maxConnections': null},
      },
      'config.httpd.maxConnections must be an integer in 1..2147483647',
    ),
    (
      'null boolean',
      {
        'camera': {'releaseOnFocusFailure': null},
      },
      'config.camera.releaseOnFocusFailure must be boolean',
    ),
    (
      'null enumeration',
      {
        'httpd': {'whenFull': null},
      },
      'config.httpd.whenFull must be one of wait, refuse',
    ),
    (
      'duration beyond 32 bits',
      {
        'httpd': {'firstByteTimeoutMs': 9223372036854775807},
      },
      'config.httpd.firstByteTimeoutMs must be an integer in 0..2147483647',
    ),
    (
      'empty accepted host',
      {
        'httpd': {
          'acceptedHosts': ['fixture.example', ''],
        },
      },
      'config.httpd.acceptedHosts has an empty name',
    ),
    (
      'a 1200x900 thumbnail',
      {
        'media': {'thumbnailWidth': 1200, 'thumbnailHeight': 900},
      },
      'config.media: a 1200x900 thumbnail at quality 85 (s422) takes 73186 '
          'bytes; the EXIF APP1 segment leaves room for 64875',
    ),
    (
      'a 720x540 thumbnail at quality 100',
      {
        'media': {
          'thumbnailWidth': 720,
          'thumbnailHeight': 540,
          'quality': 100,
        },
      },
      'config.media: a 720x540 thumbnail at quality 100 (s422) takes 73235 '
          'bytes; the EXIF APP1 segment leaves room for 64875',
    ),
    (
      'a thumbnail too large to draw',
      {
        'media': {'thumbnailWidth': 65500, 'thumbnailHeight': 65500},
      },
      'config.media: a 65500x65500 thumbnail at quality 85 (s422) takes at '
          'least 50282508 bytes; the EXIF APP1 segment leaves room for 64875',
    ),
    (
      'a movie view too long for the movie user data',
      {
        'media': {'movieViewLongEdge': 2972},
      },
      'config.media: a 2972x2230 movie view at quality 85 (s422) takes '
          '266505 bytes; the movie user data leaves room for 262136',
    ),
    (
      'a movie view too large to draw',
      {
        'media': {'movieViewLongEdge': 65500},
      },
      'config.media: a 65500x49126 movie view at quality 85 (s422) takes at '
          'least 37711881 bytes; the movie user data leaves room for 262136',
    ),
    for (final (section, key, min) in [
      ('media', 'viewLongEdge', 16),
      ('media', 'dngPreviewLongEdge', 16),
      ('media', 'movieViewLongEdge', 16),
      ('media', 'thumbnailWidth', 16),
      ('media', 'thumbnailHeight', 16),
      ('webApi', 'liveViewWidth', 1),
      ('webApi', 'liveViewHeight', 1),
    ])
      for (final value in [65501, 65536])
        (
          '$section.$key $value exceeds the generated edge limit',
          {
            section: {key: value},
          },
          'config.$section.$key must be an integer in $min..65500',
        ),
    ('array root', <Object?>[], 'config must be an object'),
  ]) {
    test('configuration refuses $name', () {
      final directory = Directory.systemTemp.createTempSync('gr2-config-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final file = File('${directory.path}/config.json')
        ..writeAsStringSync(jsonEncode(config));
      expect(
        () => Gr2CommandConfiguration.fromArguments(
          gr2ArgumentParser().parse(['--config', file.path]),
        ),
        _formatError(message),
      );
    });
  }

  for (final edge in [16, 65500]) {
    test('configuration preserves $edge generated view edges', () {
      final media = _parse(
        [],
        config: {
          'media': {
            'viewLongEdge': edge,
            'dngPreviewLongEdge': edge,
            'thumbnailWidth': 16,
            'thumbnailHeight': 16,
            'movieViewLongEdge': 16,
          },
        },
      ).emulator.media;
      expect((media.viewLongEdge, media.dngPreviewLongEdge), (edge, edge));
      expect((media.thumbnailWidth, media.thumbnailHeight), (16, 16));
      expect(media.movieViewLongEdge, 16);
    });
  }

  for (final (width, height) in [(65500, 1), (1, 65500)]) {
    test('configured $width x $height live view decodes unchanged', () async {
      final config = _parse(
        ['--port', '0', '--pictures', '0'],
        config: {
          'camera': {'accessPointStartDurationMs': 0, 'mountDurationMs': 0},
          'media': {
            'thumbnailWidth': 16,
            'thumbnailHeight': 16,
            'movieViewLongEdge': 16,
          },
          'webApi': {
            'liveViewWidth': width,
            'liveViewHeight': height,
            'liveViewFrameLimit': 1,
          },
        },
      );
      expect(
        (
          config.emulator.webApi.liveViewWidth,
          config.emulator.webApi.liveViewHeight,
        ),
        (width, height),
      );
      final emulator = Gr2Emulator(options: config.emulator);
      addTearDown(emulator.close);
      await emulator.start();
      final peer = await Peer.connect(emulator.port);
      addTearDown(peer.close);
      peer.socket.write(
        'GET /v1/liveview HTTP/1.1\r\nHost: 192.168.0.1\r\n\r\n',
      );
      final header = await peer.until('\r\n\r\n');
      expect(header, startsWith('HTTP/1.1 200 OK\r\n'));
      expect(
        header,
        contains(
          'Content-Type: multipart/x-mixed-replace; '
          'boundary=--boundarydonotcross\r\n',
        ),
      );
      const partHeader =
          '--boundarydonotcross\r\nContent-type: image/jpg\r\n\r\n';
      expect(await peer.until('\r\n\r\n'), partHeader);
      // One frame, then the configured limit closes the stream. No external
      // decoder is needed: the existing test decoder reconstructs every pixel.
      final framed = await peer.bytes(1 << 20);
      const trailer = '\r\n\r\n$partHeader';
      expect(latin1.decode(framed), endsWith(trailer));
      final jpeg = Uint8List.sublistView(
        framed,
        0,
        framed.length - trailer.length,
      );
      expect(isDecodableJpeg(jpeg), isTrue);
      final decoded = decodeBaselineJpeg(jpeg);
      expect((decoded.width, decoded.height), (width, height));
      expect(decoded.rgb.length, width * height * 3);
    });
  }

  test('configuration accepts a 640x480 thumbnail at every quality', () {
    for (final subsampling in JpegSubsampling.values) {
      for (var quality = 1; quality <= 100; quality++) {
        final media = _parse(
          [],
          config: {
            'media': {
              'thumbnailWidth': 640,
              'thumbnailHeight': 480,
              'quality': quality,
              'subsampling': subsampling.name,
            },
          },
        ).emulator.media;
        expect((media.thumbnailWidth, media.quality), (640, quality));
      }
    }
  });

  test('configuration accepts a thumbnail that fits only some names', () {
    // R0010001.JPG's thumbnail fits; R0010002.JPG's does not, and is
    // left out of that file (generator_test.dart).
    final media = _parse(
      [],
      config: {
        'media': {
          'thumbnailWidth': 688,
          'thumbnailHeight': 516,
          'quality': 99,
          'subsampling': 's420',
        },
      },
    ).emulator.media;
    expect(media.thumbnailWidth, 688);
  });

  test('configuration accepts the longest movie view that fits', () {
    // R0010002.MOV's 2970x2228 still fits; R0010008.MOV's does not, and
    // is drawn smaller (generator_test.dart).
    final media = _parse(
      [],
      config: {
        'media': {'movieViewLongEdge': 2971},
      },
    ).emulator.media;
    expect(media.movieViewLongEdge, 2971);
  });

  for (final (arguments, message) in [
    (['--bind', 'localhost'], 'bind must be a numeric IPv4 or IPv6 address'),
    (
      ['--control-bind', ''],
      'control-bind must be a numeric IPv4 or IPv6 '
          'address',
    ),
    (
      ['--dcim', '.', '--pictures', '3'],
      '--pictures and --dcim exclude each '
          'other',
    ),
    (['--mac', '00:00:5E:00:53'], 'mac must be six colon-separated hex bytes'),
    (['--serial', '1234567'], 'serial must contain eight decimal digits'),
    (['--firmware', '3'], 'firmware must contain two hex bytes, M.mm'),
    (['--port', '65536'], 'port must be an integer in 0..65535'),
    (['--pictures=-1'], 'pictures must be an integer in 0..100000'),
    (['extra'], 'unexpected positional arguments'),
  ]) {
    test('arguments refuse ${arguments.join(' ')}', () {
      expect(() => _parse(arguments), _formatError(message));
    });
  }

  // research/protocol/gr2-emulator.md §1-§2: the library and the executable
  // default to the same synthetic identity, firmware 3.00, and 8 generated
  // pictures.
  test('identity and card defaults agree between the library and the '
      'executable', () {
    for (final options in [const Gr2EmulatorOptions(), _parse([]).emulator]) {
      expect(options.macAddress, [0x00, 0x00, 0x5e, 0x00, 0x53, 0x01]);
      expect(options.serialNumber, 0x01234567);
      expect(options.firmwareVersion, 0x03000000);
      expect(options.generatedPictures, 8);
    }
  });

  test('arguments set identity, start state and stations', () {
    final options = _parse([
      '--bind',
      '::1',
      '--port',
      '1234',
      '--start',
      'off',
      '--manual-stations',
      '--mac',
      '00:00:5e:00:53:7f',
      '--serial',
      '76543210',
      '--firmware',
      '2.1a',
    ]).emulator;
    expect(options.bind, '::1');
    expect(options.port, 1234);
    expect(options.initialState, Gr2InitialState.off);
    expect(options.automaticStation, isFalse);
    expect(options.macAddress, [0x00, 0x00, 0x5e, 0x00, 0x53, 0x7f]);
    expect(options.serialNumber, 0x76543210);
    expect(options.firmwareVersion, 0x021a0000);
  });

  test(
    'identity arguments reach the camera props and Wi-Fi defaults',
    () async {
      final config = _parse(
        [
          '--port',
          '0',
          '--pictures',
          '0',
          '--mac',
          '00:00:5E:00:53:7F',
          '--serial',
          '76543210',
          '--firmware',
          '2.1a',
        ],
        config: {
          'camera': {'accessPointStartDurationMs': 0, 'mountDurationMs': 0},
        },
      );
      final emulator = Gr2Emulator(options: config.emulator);
      addTearDown(emulator.close);
      await emulator.start();
      final props = await cameraJson(emulator.port, '/v1/props');
      expect(props['macAddress'], '00:00:5e:00:53:7f');
      expect(props['serialNo'], '76543210');
      expect(props['firmwareVersion'], '02.1A');
      // `FUN_a00e5ba2`: `RICOH_` and the last three MAC bytes; the key is
      // the last four, both in upper-case hex.
      expect(props['ssid'], 'RICOH_00537F');
      expect(props['key'], '5E00537F');
      final device = await cameraJson(emulator.port, '/v1/params/device');
      expect(device['ssid'], 'RICOH_00537F');
      expect(device['key'], '5E00537F');
    },
  );

  test('--start off leaves the camera powered off and unreachable', () async {
    final config = _parse(['--start', 'off', '--port', '0', '--pictures', '0']);
    final emulator = Gr2Emulator(options: config.emulator);
    addTearDown(emulator.close);
    await emulator.start();
    expect(emulator.camera.power.powered, isFalse);
    expect(emulator.camera.power.accessPointUp, isFalse);
    expect(emulator.isListening, isFalse);
  });

  for (final (name, arguments, config, message) in [
    (
      'a name for --bind',
      ['--bind', 'localhost'],
      null,
      'bind must be a numeric IPv4 or IPv6 address',
    ),
    (
      'a removed configuration key',
      <String>[],
      {
        'camera': {'autoPowerOffEnabled': false},
      },
      'unknown config.camera options: autoPowerOffEnabled',
    ),
    (
      'a 16x70000 thumbnail',
      ['--port', '0', '--control-port', '0'],
      {
        'media': {'thumbnailWidth': 16, 'thumbnailHeight': 70000},
      },
      'config.media.thumbnailHeight must be an integer in 16..65500',
    ),
    (
      'a movie view too long for the movie user data',
      ['--port', '0', '--control-port', '0'],
      {
        'media': {'movieViewLongEdge': 4000},
      },
      'config.media: a 4000x3000 movie view at quality 85 (s422) takes '
          '375443 bytes; the movie user data leaves room for 262136',
    ),
    (
      'a 65501-pixel live view',
      ['--port', '0', '--control-port', '0'],
      {
        'webApi': {'liveViewWidth': 65501, 'liveViewHeight': 1},
      },
      'config.webApi.liveViewWidth must be an integer in 1..65500',
    ),
  ]) {
    test('executable answers $name with usage and status 64', () async {
      final extra = <String>[];
      if (config != null) {
        final directory = Directory.systemTemp.createTempSync('gr2-config-');
        addTearDown(() => directory.deleteSync(recursive: true));
        final file = File('${directory.path}/config.json')
          ..writeAsStringSync(jsonEncode(config));
        extra.addAll(['--config', file.path]);
      }
      final process = await startExecutable([...arguments, ...extra]);
      addTearDown(() => process.kill(ProcessSignal.sigkill));
      final output = utf8.decodeStream(process.stdout);
      final errors = await utf8.decodeStream(process.stderr);
      expect(await process.exitCode.timeout(const Duration(seconds: 30)), 64);
      expect(await output, isEmpty);
      expect(errors, startsWith('FormatException: $message\n'));
      expect(errors, contains('--control-port'));
      expect(errors, isNot(contains('Unhandled')));
    });
  }
}
