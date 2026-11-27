import 'dart:typed_data';

import 'package:gr2_emulator/gr2_emulator.dart';
import 'package:gr2_emulator/src/media/media.dart' as media;
import 'package:test/test.dart';

import '../media/support/baseline_decoder.dart';
import 'e2e_support.dart';

void main() {
  for (final (size, expectedWidth, expectedHeight) in [
    (0, 96, 64),
    (480 << 16 | 640, 96, 72),
    (720 << 16 | 1280, 96, 54),
    (1080 << 16 | 1920, 96, 54),
  ]) {
    test(
      'control MOVIE_SIZE=$size captures downloadable full and view',
      () async {
        final emulator = Gr2Emulator(
          options: const Gr2EmulatorOptions(
            generatedPictures: 0,
            camera: CameraOptions(
              accessPointStartDuration: Duration.zero,
              mountDuration: Duration.zero,
              focusDuration: Duration(milliseconds: 2),
              shutterLag: Duration(milliseconds: 2),
              storeDuration: Duration(milliseconds: 2),
            ),
            media: MediaOptions(movieViewLongEdge: 96),
          ),
        );
        final server = Gr2ControlServer(emulator);
        addTearDown(emulator.close);
        addTearDown(server.close);
        await emulator.start();
        await server.start();
        expect(fileCount(await cameraJson(emulator.port, '/v1/photos')), 0);
        expect(
          (await control(
            server.port,
            'mode',
            body: {'value': 'MOVIE'},
          ))['accepted'],
          isTrue,
        );
        expect(
          (await control(
            server.port,
            'property',
            body: {'name': 'MOVIE_SIZE', 'value': size},
          ))['accepted'],
          isTrue,
        );
        expect(emulator.camera.properties.get(Gr2Property.movieSize), size);
        final start = await cameraJson(
          emulator.port,
          '/v1/camera/shoot/start',
          method: 'POST',
        );
        expect(start['errCode'], 200);
        await until(() => emulator.camera.capture.recording);
        final finish = await cameraJson(
          emulator.port,
          '/v1/camera/shoot/finish',
          method: 'POST',
        );
        expect(finish['errCode'], 200);
        await until(
          () =>
              !emulator.camera.capture.recording &&
              emulator.camera.storages.database.count == 1,
        );
        final listed = await cameraJson(emulator.port, '/v1/photos');
        expect(listed['dirs'], [
          {
            'name': '100RICOH',
            'files': ['R0010001.MOV'],
          },
        ]);
        final info = await cameraJson(emulator.port, '/v1/photos/latest/info');
        expect(info['captured'], isTrue);

        // Fetch both before checking: the zero-shape bug returned 500 for both.
        final full = await _download(emulator.port, '/v1/photos/latest');
        final view = await _download(
          emulator.port,
          '/v1/photos/latest?size=view',
        );
        expect(
          [full.header.split('\r\n').first, view.header.split('\r\n').first],
          ['HTTP/1.1 200 OK', 'HTTP/1.1 200 OK'],
        );
        expect(full.header, contains('Content-Type: video/quicktime'));
        expect(view.header, contains('Content-Type: image/jpeg'));
        expect(String.fromCharCodes(full.body.sublist(4, 8)), 'ftyp');
        final source = media.MemoryByteSource(full.body);
        final span = media.locateMovView(source).valueOrNull;
        expect(span, isNotNull);
        expect(source.read(span!.offset, span.length), view.body);
        final decoded = decodeBaselineJpeg(view.body);
        expect(
          (decoded.width, decoded.height),
          (expectedWidth, expectedHeight),
        );
        expect(decoded.rgb.length, expectedWidth * expectedHeight * 3);
        expect(
          view.body,
          media.generateViewJpeg(
            fileName: 'R0010001.MOV',
            longEdge: 96,
            width: expectedWidth,
            height: expectedHeight,
          ),
        );
      },
    );
  }
}

// Keep error headers too: the camera's 500 page has no Content-Length.
// Both statuses must reach the assertion above; successful bodies still
// require an exact Content-Length and are checked against the embedded JPEG.
Future<({String header, Uint8List body})> _download(
  int port,
  String path,
) async {
  final peer = await Peer.connect(port);
  try {
    peer.socket.write(
      'GET $path HTTP/1.1\r\n'
      'Host: 192.168.0.1\r\nConnection: close\r\n\r\n',
    );
    final header = await peer.until('\r\n\r\n');
    if (!header.startsWith('HTTP/1.1 200 OK\r\n')) {
      return (header: header, body: Uint8List(0));
    }
    final match = RegExp(
      r'Content-Length:\s*(\d+)',
      caseSensitive: false,
    ).firstMatch(header);
    expect(match, isNotNull, reason: header);
    final length = int.parse(match![1]!);
    final body = await peer.bytes(length);
    expect(body.length, length);
    return (header: header, body: body);
  } finally {
    await peer.close();
  }
}
