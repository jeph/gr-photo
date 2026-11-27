import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:gr2_emulator/src/camera/camera.dart';
import 'package:gr2_emulator/src/camera/capture.dart';
import 'package:gr2_emulator/src/camera/card.dart';
import 'package:gr2_emulator/src/camera/options.dart';
import 'package:gr2_emulator/src/camera/property.dart';
import 'package:gr2_emulator/src/card_content/card_content.dart';
import 'package:gr2_emulator/src/httpd/gr2_httpd.dart';
import 'package:gr2_emulator/src/httpd/httpd_options.dart';
import 'package:gr2_emulator/src/httpd/web_app.dart';
import 'package:gr2_emulator/src/media/media.dart' hide MemoryByteSource;
import 'package:gr2_emulator/src/webapi/photos.dart';
import 'package:gr2_emulator/src/webapi/web_api.dart';
import 'package:gr2_emulator/src/webapi/web_api_options.dart';
import 'package:gr2_emulator/src/wire/parameters.dart';
import 'package:gr2_emulator/src/wire/replies.dart';
import 'package:gr2_emulator/src/wire/routes.dart';
import 'package:test/test.dart';

import '../httpd/support.dart' as http;

const _media = MediaOptions(
  fullSizeDivisor: 128,
  viewLongEdge: 32,
  dngPreviewLongEdge: 32,
  movieViewLongEdge: 32,
  thumbnailWidth: 16,
  thumbnailHeight: 12,
);

/// The answer to [path], its posted load run and delivered at once.
Future<WebAnswer> _get(Gr2WebApi api, String path, int connection) => _settled(
  api.handle(
    WebRequest(
      connection: connection,
      method: WebMethod.get,
      uri: path,
      body: Uint8List(0),
    ),
  ),
);

Future<WebAnswer> _settled(WebAnswer answer) async =>
    answer is WebLoad ? (await answer.loaded)() : answer;

/// The named path of [row]'s primary file.
String _named(DcfObject row) =>
    '/v1/photos/${row.dirName}/${row.fileName(row.primaryKind)}';

void main() {
  late Gr2Camera camera;
  late Gr2WebApi api;
  setUp(() {
    camera = Gr2Camera(
      recorder: const GeneratedCaptureRecorder(options: _media),
      options: const CameraOptions(mountDuration: Duration.zero),
      clock: () => DateTime(2026, 11, 19, 12),
    );
    populateGeneratedCard(camera.storages.internal, count: 4, options: _media);
    api = Gr2WebApi(
      camera,
      options: const WebApiOptions(
        media: _media,
        liveViewWidth: 32,
        liveViewHeight: 24,
      ),
    );
  });
  tearDown(() async {
    await api.close();
    await camera.dispose();
  });

  test(
    'list buffer lasts until close and info reads actual file metadata',
    () async {
      final list = await _get(api, '/v1/photos', 1) as WebJson;
      expect(jsonDecode(list.text), containsPair('errCode', 200));
      expect(list.text, contains('R0010001.JPG'));
      expect(api.state['lists'], 1);
      expect(
        (await _get(api, '/v1/photos?order=desc', 2) as WebJson).text,
        '{"errCode": 406,"errMsg": "Not Acceptable"}\n',
      );
      // research/protocol/gr2-http-api.md §6.1: an open list blocks only
      // lists; the image and /info handlers (FUN_a02b4cae, FUN_a02b4d6c)
      // do not test it.
      final first = camera.storages.database.objects.first;
      final firstPath =
          '/v1/photos/${first.dirName}/${first.fileName(DcfFileKind.jpeg)}';
      expect(await _get(api, firstPath, 5), isA<WebMedia>());
      final openInfo = await _get(api, '$firstPath/info', 6) as WebJson;
      expect(openInfo.text, contains('"errCode" : 200,'));
      api
        ..connectionClosed(5)
        ..connectionClosed(6)
        ..connectionClosed(2);
      expect(api.state['lists'], 1);
      api.connectionClosed(1);
      expect(await _get(api, '/v1/photos', 3), isA<WebJson>());
      api.connectionClosed(3);
      final row = camera.storages.database.objects.first;
      final info = await _get(
        api,
        '/v1/photos/${row.dirName}/${row.fileName(DcfFileKind.jpeg)}/info',
        4,
      ) as WebJson;
      // gr2-http-api.md §6.5: `av` and `xv` print with `%.1f`, `sv` with
      // `%d`; the generated first picture is F2.8, ISO 100, 1/250 s, 0 EV.
      expect(
        info.text,
        contains(
          '"av" : "2.8",\n"sv" : "100",\n"tv" : "1.250",\n"xv" : "0.0",\n',
        ),
      );
      expect(
        jsonDecode(info.text),
        allOf(
          containsPair('captured', true),
          containsPair('file', row.fileName(DcfFileKind.jpeg)),
          containsPair('cameraModel', 'GR II'),
        ),
      );
      expect(api.state['info'], 1);
      api.connectionClosed(4);
      expect(api.state['info'], 0);
    },
  );

  // research/protocol/gr2-emulator.md §2 [design]: an imported JPEG whose
  // metadata cannot be read shows zero exposure fields. `tv` and `xv` are
  // what the firmware prints for a stored 0 (`0.1` and `0.0`); it would
  // print `av` `1.0` and `sv` `50`, so `0.0` and `0` mark the missing data.
  test('info of unreadable metadata prints the zero fields', () async {
    final temporary = Directory.systemTemp.createTempSync('gr2-info-');
    addTearDown(() => temporary.deleteSync(recursive: true));
    File('${temporary.path}/100RICOH/R0010001.JPG')
      ..createSync(recursive: true)
      ..writeAsBytesSync(
        encodeJpeg(drawTestCard(width: 32, height: 24, lines: const ['X'])),
      );
    final imported = Gr2Camera(
      recorder: const GeneratedCaptureRecorder(options: _media),
      clock: () => DateTime(2026, 11, 19, 12),
    );
    populateDirectoryCard(
      imported.storages.internal,
      temporary.path,
      options: _media,
      report: (_) {},
    );
    final importedApi = Gr2WebApi(
      imported,
      options: const WebApiOptions(media: _media),
    );
    addTearDown(() async {
      await importedApi.close();
      await imported.dispose();
    });
    final info = await _get(
      importedApi,
      '/v1/photos/100RICOH/R0010001.JPG/info',
      1,
    ) as WebJson;
    expect(
      info.text,
      contains('"av" : "0.0",\n"sv" : "0",\n"tv" : "0.1",\n"xv" : "0.0",\n'),
    );
  });

  // FUN_a02a4646 passes `order` and `after` to the list query; GR Photo
  // pages with `after=<dir/file>` (research/protocol/gr2-http-api.md §6).
  test('the list follows order and after', () async {
    Future<List<String>> stems(String query, int connection) async {
      final list = await _get(api, '/v1/photos$query', connection) as WebJson;
      api.connectionClosed(connection);
      final body = jsonDecode(list.text) as Map<String, dynamic>;
      final out = <String>[];
      for (final dir in body['dirs'] as List<dynamic>) {
        final map = dir as Map<String, dynamic>;
        for (final file in map['files'] as List<dynamic>) {
          final stem = '${map['name']}/${(file as String).split('.').first}';
          if (out.isEmpty || out.last != stem) out.add(stem);
        }
      }
      return out;
    }

    final ascending = await stems('', 1);
    expect(ascending, hasLength(4));
    expect(await stems('?order=asc', 2), ascending);
    expect(await stems('?order=desc', 3), ascending.reversed);
    expect(await stems('?after=${ascending.first}.JPG', 4), ascending.skip(1));
  });

  // \[design\] Routes GR Photo does not call answer the 404 page without
  // taking the list buffer or a transfer.
  test('uncalled photo routes answer the 404 page', () async {
    final row = camera.storages.database.objects.first;
    for (final path in [
      '/v1/dirs',
      '/v1/photos/${row.dirName}',
      '/v1/photos/1',
      '/v1/photos/1/info',
      '/v1/photos/current',
      '/v1/photos/current/info',
    ]) {
      final answer = await _get(api, path, 1);
      expect((answer as WebStatusPage).page, WebPage.notFound, reason: path);
      expect(api.state['lists'], 0, reason: path);
      expect((api.state['images'], api.state['info']), (0, 0), reason: path);
    }
  });

  // FUN_a02b4e0a, FUN_a02b4cae and FUN_a02b4d6c answer the 406 line while
  // the card's file database is not ready, before taking anything.
  test('photo routes answer 406 while the database is not ready', () async {
    final row = camera.storages.database.objects.first;
    camera.properties.set(Gr2Property.dcfReady, 0);
    for (final path in [
      '/v1/photos',
      _named(row),
      '${_named(row)}/info',
      '/v1/photos/latest/info',
    ]) {
      final answer = await _get(api, path, 1);
      expect((answer as WebJson).text, fixedReply(406), reason: path);
      expect(api.state['lists'], 0, reason: path);
      expect((api.state['images'], api.state['info']), (0, 0), reason: path);
    }
  });

  // The latest lookups FUN_a02be048 and FUN_a02bdd58 (for /info) find
  // nothing on an empty medium: the 404 page, with nothing counted.
  test('latest info on an empty medium answers the 404 page', () async {
    final empty = Gr2Camera(
      recorder: const GeneratedCaptureRecorder(options: _media),
      options: const CameraOptions(mountDuration: Duration.zero),
      clock: () => DateTime(2026, 11, 19, 12),
    );
    final emptyApi = Gr2WebApi(empty);
    addTearDown(() async {
      await emptyApi.close();
      await empty.dispose();
    });
    expect(empty.storages.databaseReady, isTrue);
    final answer = await _get(emptyApi, '/v1/photos/latest/info', 1);
    expect((answer as WebStatusPage).page, WebPage.notFound);
    expect(emptyApi.state['info'], 0);
  });

  test('all media representations and transfer ceiling', () async {
    var connection = 1;
    for (final row in camera.storages.database.objects) {
      for (final kind in row.files.keys) {
        final path = '/v1/photos/${row.dirName}/${row.fileName(kind)}';
        for (final size in ['full', 'view']) {
          final number = connection++;
          final answer =
              await _get(api, '$path?size=$size', number) as WebMedia;
          final bytes = await answer.read(0, answer.length);
          expect(bytes.length, answer.length);
          // research/protocol/gr2-http-api.md §6.3: every `view` is the
          // JPEG preview, so a DNG's or a movie's is sent as image/jpeg.
          expect(
            answer.type,
            size == 'view'
                ? WebMediaType.jpeg
                : switch (kind) {
                    DcfFileKind.jpeg => WebMediaType.jpeg,
                    DcfFileKind.dng => WebMediaType.dng,
                    DcfFileKind.movie => WebMediaType.quickTime,
                  },
            reason: '$path?size=$size',
          );
          if (size == 'view' || kind == DcfFileKind.jpeg) {
            expect(bytes.take(2), [0xff, 0xd8]);
          }
          api.connectionClosed(number);
        }
        final number = connection++;
        final thumb = await _get(api, '$path?size=thumb', number);
        if (kind == DcfFileKind.jpeg) {
          expect(thumb, isA<WebMedia>());
        } else {
          expect((thumb as WebStatusPage).page, WebPage.notFound);
          expect(api.state['images'], 0);
        }
        api.connectionClosed(number);
      }
    }
    final jpeg = camera.storages.database.objects.firstWhere(
      (object) => object.primaryKind == DcfFileKind.jpeg,
    );
    final path =
        '/v1/photos/${jpeg.dirName}/${jpeg.fileName(DcfFileKind.jpeg)}';
    for (var i = 0; i < 6; i++) {
      expect(await _get(api, path, 100 + i), isA<WebMedia>());
    }
    final seventh = await _get(api, path, 106) as WebStatusPage;
    expect(seventh.page, WebPage.internalServerError);
    expect(api.state['images'], 6);
    api.connectionClosed(100);
    expect(await _get(api, path, 107), isA<WebMedia>());
  });

  test(
    'missing file differs from accepted loader failure and no fallback',
    () async {
      final row = camera.storages.database.objects.first;
      final path =
          '/v1/photos/${row.dirName}/${row.fileName(DcfFileKind.jpeg)}';
      // An unknown extension is refused in the handler, before any load.
      final refused = api.handle(
        WebRequest(
          connection: 1,
          method: WebMethod.get,
          uri: '/v1/photos/${row.dirName}/R0010001.XYZ',
          body: Uint8List(0),
        ),
      );
      expect((refused as WebStatusPage).page, WebPage.notFound);
      row.files[DcfFileKind.jpeg] = MemoryByteSource(
        Uint8List.fromList([1, 2, 3, 4]),
      );
      expect(await _get(api, '$path/info', 2), isA<WebStatusPage>());
      api.connectionClosed(2);
      row.files[DcfFileKind.jpeg] = MemoryByteSource(
        generateJpegFile(
          fileName: row.fileName(DcfFileKind.jpeg),
          withView: false,
          options: _media,
          fields: ExifFields(width: 640, height: 480, dateTime: DateTime(2026)),
        ),
      );
      expect(await _get(api, '$path?size=view', 3), isA<WebHangUp>());
    },
  );

  group('loader failures answer after counting', () {
    // Checks that [path] was accepted: the loader's 404 page or hang-up,
    // and no transfer left counted (`FUN_a02b57ee`).
    Future<void> expectLoaderFailure(
      String path,
      int connection, {
      bool hangUp = false,
    }) async {
      final posted = api.handle(
        WebRequest(
          connection: connection,
          method: WebMethod.get,
          uri: path,
          body: Uint8List(0),
        ),
      );
      expect(posted, isA<WebLoad>(), reason: path);
      final answer = await _settled(posted);
      if (hangUp) {
        expect(answer, isA<WebHangUp>(), reason: path);
      } else {
        expect((answer as WebStatusPage).page, WebPage.notFound, reason: path);
      }
      expect(api.state['images'], 0, reason: path);
      expect(api.state['info'], 0, reason: path);
      api.connectionClosed(connection);
    }

    // Oracle t8-photo-by-name-dng-thumb: no synchronous answer, the load
    // job is posted; the loader has no thumb mode for DNG or MOV (-2).
    test('thumb of a DNG or a movie', () async {
      var connection = 1;
      for (final kind in [DcfFileKind.dng, DcfFileKind.movie]) {
        final row = camera.storages.database.objects.firstWhere(
          (object) => object.primaryKind == kind,
        );
        await expectLoaderFailure(
          '/v1/photos/${row.dirName}/${row.fileName(kind)}?size=thumb',
          connection++,
        );
      }
    });

    // Oracle t8-photo-by-name-not-in-database: the handler only formats
    // the path; the loader's existence check fails (-2).
    test('a file the card does not hold', () async {
      final count = camera.storages.database.count;
      for (final suffix in ['', '/info', '?size=view']) {
        await expectLoaderFailure('/v1/photos/100RICOH/R0019999.JPG$suffix', 1);
      }
      expect(camera.storages.database.count, count);
      final row = camera.storages.database.objects.firstWhere(
        (object) => object.primaryKind == DcfFileKind.jpeg,
      );
      final path = _named(row);
      row.files.remove(DcfFileKind.jpeg);
      await expectLoaderFailure(path, 2);
      await expectLoaderFailure('$path/info', 3);
    });

    test('an empty or unreadable file closes the connection', () async {
      final row = camera.storages.database.objects.firstWhere(
        (object) => object.primaryKind == DcfFileKind.jpeg,
      );
      final path =
          '/v1/photos/${row.dirName}/${row.fileName(DcfFileKind.jpeg)}';
      row.files[DcfFileKind.jpeg] = MemoryByteSource.empty();
      await expectLoaderFailure(path, 1, hangUp: true);
      row.files[DcfFileKind.jpeg] = _Unreadable();
      await expectLoaderFailure(path, 2, hangUp: true);
      await expectLoaderFailure('$path/info', 3, hangUp: true);
    });

    // An empty file reads "successfully" for the header (`FUN_a02b22e8`
    // returns the requested count), the parser rejects the cleared buffer
    // and the loader returns -2: job case 0x50 sets the count to 0 and
    // `FUN_a02b57ee` answers the 404 page. Only `full` asks for 0 bytes
    // and closes. An open failure closes for every size.
    test('an empty file answers the 404 page for its parts', () async {
      var connection = 1;
      for (final (kind, parts) in [
        (DcfFileKind.jpeg, ['?size=thumb', '?size=view', '/info']),
        (DcfFileKind.dng, ['?size=view', '/info']),
        (DcfFileKind.movie, ['?size=view']),
      ]) {
        final row = camera.storages.database.objects.firstWhere(
          (object) => object.primaryKind == kind,
        );
        final path = '/v1/photos/${row.dirName}/${row.fileName(kind)}';
        row.files[kind] = MemoryByteSource.empty();
        for (final part in parts) {
          await expectLoaderFailure('$path$part', connection++);
        }
        await expectLoaderFailure(path, connection++, hangUp: true);
        row.files[kind] = _Unreadable();
        for (final part in parts) {
          await expectLoaderFailure('$path$part', connection++, hangUp: true);
        }
      }
    });

    // The movie `/info` mode sets the count to 1 without opening the file
    // (`FUN_a02b7d78`): only the existence test can fail.
    test('movie info answers without reading the file', () async {
      final row = camera.storages.database.objects.firstWhere(
        (object) => object.primaryKind == DcfFileKind.movie,
      );
      final path =
          '/v1/photos/${row.dirName}/${row.fileName(DcfFileKind.movie)}/info';
      for (final (i, source) in [
        MemoryByteSource.empty(),
        _Unreadable(),
      ].indexed) {
        row.files[DcfFileKind.movie] = source;
        final answer = await _get(api, path, 1 + i);
        // research/protocol/gr2-http-api.md §6.5: a movie's `/info` has no
        // exposure members.
        final members = (jsonDecode((answer as WebJson).text) as Map).keys;
        expect(members, ['errCode', 'errMsg', 'captured', 'dir', 'file']);
        api.connectionClosed(1 + i);
      }
    });

    test('failed loads do not hold transfer slots', () async {
      for (var i = 0; i < 6; i++) {
        expect(
          await _get(api, '/v1/photos/100RICOH/R0019999.JPG', 100 + i),
          isA<WebStatusPage>(),
        );
      }
      final jpeg = camera.storages.database.objects.firstWhere(
        (object) => object.primaryKind == DcfFileKind.jpeg,
      );
      expect(await _get(api, _named(jpeg), 106), isA<WebMedia>());
      expect(api.state['images'], 1);
    });
  });

  // \[design\] `_xs` answers the 404 page for every kind, without a
  // transfer (research/protocol/gr2-http-api.md §6.3).
  test('_xs is refused without a transfer', () async {
    for (final row in camera.storages.database.objects) {
      final answer = await _get(api, '${_named(row)}?size=_xs', 1);
      expect((answer as WebStatusPage).page, WebPage.notFound);
      expect(api.state['images'], 0);
    }
    expect(camera.storages.database.count, 4);
  });

  // GR Photo's reduced size is `xs`, which firmware 3.00 does not know
  // (it spells it `_xs`): the parameter parser refuses it with the 400
  // line (research/protocol/gr2-http-api.md §6.3).
  test('xs is refused with the 400 line', () async {
    for (final row in camera.storages.database.objects) {
      final answer = await _get(api, '${_named(row)}?size=xs', 1);
      expect((answer as WebJson).text, startsWith('{"errCode": 400,'));
      expect(api.state['images'], 0);
    }
  });

  DcfObject jpegRow() => camera.storages.database.objects.firstWhere(
    (object) => object.primaryKind == DcfFileKind.jpeg,
  );

  group('transfer counters (FUN_a02b57ee, FUN_a02b5790)', () {
    // Oracle run of the real handlers: a failed load's connection closes
    // between another transfer's admission and its load completion.
    test('a failed load closing before a pending load drops its answer', () {
      final photos = WebPhotos(camera);
      WebPhotoLoad admit(String uri, int connection) {
        final route = matchRoute(WebMethod.get.token, uri)!;
        return photos.handle(
          WebRequest(
            connection: connection,
            method: WebMethod.get,
            uri: uri,
            body: Uint8List(0),
          ),
          route,
          parseParameters(route, uri),
        ) as WebPhotoLoad;
      }

      final row = jpegRow();
      final info =
          '/v1/photos/${row.dirName}/'
          '${row.fileName(DcfFileKind.jpeg)}/info';
      final failed = admit('/v1/photos/100RICOH/R0019999.JPG', 1);
      expect((failed.load()() as WebStatusPage).page, WebPage.notFound);
      expect((photos.images, photos.info), (0, 0));
      final pending = admit(info, 2);
      expect((photos.images, photos.info), (0, 1));
      final deliver = pending.load();
      photos.connectionClosed(1);
      expect((photos.images, photos.info), (0, 0));
      expect(deliver(), isA<WebNoAnswer>());
      expect((photos.images, photos.info), (0, 0));
      expect(pending.load, throwsStateError);

      // Without the close in between the same load answers.
      photos.reset();
      expect(
        (admit('/v1/photos/100RICOH/R0019999.JPG', 3).load()() as WebStatusPage)
            .page,
        WebPage.notFound,
      );
      final answered = admit(info, 4);
      expect(answered.load()(), isA<WebJson>());
      photos.connectionClosed(3);
      expect((photos.images, photos.info), (0, 0));
    });

    // The same interleaving through the daemon. In the firmware the result
    // is a later message of the web API task, which runs after a close
    // posted before it (research/protocol/gr2-http-api.md §6.4). The
    // emulator runs the delivery when the load completes \[design\], so
    // the test releases the info load only after the failed load's
    // connection has closed (R0019999 is not on the card).
    for (final closeFirst in [true, false]) {
      test('a failed load closing ${closeFirst ? 'before' : 'after'} a '
          'pending info load is delivered', () async {
        final app = _HeldLoads(api);
        final daemon = Gr2Httpd(app, runsClock: false);
        await daemon.start(InternetAddress.loopbackIPv4, 0);
        addTearDown(daemon.stop);
        final row = jpegRow();
        const missing = '/v1/photos/100RICOH/R0019999.JPG';
        final info =
            '/v1/photos/${row.dirName}/'
            '${row.fileName(DcfFileKind.jpeg)}/info';
        final failing = await http.Client.connect(daemon.port);
        addTearDown(failing.drop);
        failing.send(http.get(missing, headers: 'Connection: close\r\n'));
        await app.admitted(missing);
        final pending = await http.Client.connect(daemon.port);
        addTearDown(pending.drop);
        pending.send(http.get(info));
        await app.admitted(info);
        expect(
          (api.state['images'], api.state['info']),
          (1, 1),
          reason: 'both loads are posted and neither is delivered yet',
        );

        Future<void> failAndClose() async {
          app.release(missing);
          expect(await failing.untilEnded(), http.page('404 Not Found'));
          await app.closed(missing);
        }

        if (closeFirst) await failAndClose();
        app.release(info);
        final answer = await app.delivered(info);
        if (closeFirst) {
          // FUN_a02b5790 found no slot for the failed load and lowered the
          // info counter: both are zero when the info load is delivered.
          expect(answer, isA<WebNoAnswer>());
          expect((api.state['images'], api.state['info']), (0, 0));
          await pumpEventQueue();
          expect(pending.length, 0);
          expect(pending.ended, isFalse);
        } else {
          final json = (answer as WebJson).text;
          final block = http.apiBlock(json.length, 'application/json');
          expect(
            await pending.untilLength(block.length + json.length),
            '$block$json',
          );
          final name = row.fileName(DcfFileKind.jpeg);
          expect(json, contains('"file" : "$name"'));
          await failAndClose();
        }
      });
    }

    test('a later piece that fails releases the transfer at once', () async {
      final daemon = Gr2Httpd(
        api,
        options: const Gr2HttpdOptions(mediaPieceSize: 1024),
        runsClock: false,
      );
      await daemon.start(InternetAddress.loopbackIPv4, 0);
      addTearDown(daemon.stop);
      final row = jpegRow();
      final file = row.files[DcfFileKind.jpeg]!;
      final bytes = file.read(0, file.length);
      expect(bytes.length, greaterThan(2048));
      row.files[DcfFileKind.jpeg] = _FailsAfterFirstRead(bytes);
      // Another image transfer stays open, so the close comes while a
      // counter is non-zero.
      final other = camera.storages.database.objects.firstWhere(
        (object) => object.primaryKind == DcfFileKind.dng,
      );
      expect(
        await _get(
          api,
          '/v1/photos/${other.dirName}/${other.fileName(DcfFileKind.dng)}',
          900,
        ),
        isA<WebMedia>(),
      );
      final client = await http.Client.connect(daemon.port);
      addTearDown(client.drop);
      client.send(
        http.get(
          '/v1/photos/${row.dirName}/${row.fileName(DcfFileKind.jpeg)}',
          headers: 'Connection: close\r\n',
        ),
      );
      final received = await client.untilEnded();
      expect(received, startsWith('HTTP/1.1 200 OK\r\n'));
      expect(received.length, lessThan(bytes.length));
      // FUN_a02b57ee released it at the failed piece; at the close
      // FUN_a02b5790 finds no slot and lowers the info counter.
      for (var i = 0; i < 50 && api.state['info'] == 0; i++) {
        await pumpEventQueue();
      }
      expect((api.state['images'], api.state['info']), (1, -1));
    });

    test('a failed load closing late drifts the info counter', () async {
      final row = jpegRow();
      final info =
          '/v1/photos/${row.dirName}/'
          '${row.fileName(DcfFileKind.jpeg)}/info';
      expect(await _get(api, _named(row), 1), isA<WebMedia>());
      final failed = await _get(api, '/v1/photos/100RICOH/R0019999.JPG', 2);
      expect((failed as WebStatusPage).page, WebPage.notFound);
      expect((api.state['images'], api.state['info']), (1, 0));
      // The firmware posts no release for a request that asked for none
      // (FUN_a02bce44): neither a transfer nor a live view or changes one.
      api.connectionClosed(50);
      expect((api.state['images'], api.state['info']), (1, 0));
      // The failed load's slot is gone: FUN_a02bd998 finds none and the
      // info counter drops instead.
      api.connectionClosed(2);
      expect((api.state['images'], api.state['info']), (1, -1));
      api.connectionClosed(1);
      expect((api.state['images'], api.state['info']), (0, -1));
      // The next info transfer brings both counters to zero: no answer.
      expect(await _get(api, info, 3), isA<WebNoAnswer>());
      api.connectionClosed(3);
      expect((api.state['images'], api.state['info']), (0, 0));
      // Its slot stays taken, so the sixth of six image transfers gets
      // none, and its close lowers the info counter, not the image one.
      for (var i = 0; i < 6; i++) {
        expect(await _get(api, _named(row), 10 + i), isA<WebMedia>());
      }
      for (var i = 0; i < 6; i++) {
        api.connectionClosed(10 + i);
      }
      expect((api.state['images'], api.state['info']), (1, -1));
      for (var i = 0; i < 5; i++) {
        expect(await _get(api, _named(row), 20 + i), isA<WebMedia>());
      }
      final seventh = await _get(api, _named(row), 25) as WebStatusPage;
      expect(seventh.page, WebPage.internalServerError);
      // Only the image handler compares its counter (§6.4): /info is
      // still answered with six image transfers counted.
      expect(await _get(api, info, 26), isA<WebJson>());
    });

    // Oracle run of FUN_a02bdd96 and FUN_a02bd964: the transfer without a
    // slot publishes its first piece, and its sent callback posts no load.
    test('a transfer without a loader slot stops after one piece', () async {
      final daemon = Gr2Httpd(api, runsClock: false);
      await daemon.start(InternetAddress.loopbackIPv4, 0);
      addTearDown(daemon.stop);
      final row = jpegRow();
      final file = row.files[DcfFileKind.jpeg]!;
      final bytes = Uint8List(400000)..setAll(0, file.read(0, file.length));
      row.files[DcfFileKind.jpeg] = MemoryByteSource(bytes);
      final path =
          '/v1/photos/${row.dirName}/${row.fileName(DcfFileKind.jpeg)}';
      // Repeat the drift of the test above, which leaves one slot taken.
      expect(await _get(api, path, 1001), isA<WebMedia>());
      expect(
        await _get(api, '/v1/photos/100RICOH/R0019999.JPG', 1002),
        isA<WebStatusPage>(),
      );
      api
        ..connectionClosed(1002)
        ..connectionClosed(1001);
      expect(await _get(api, '$path/info', 1003), isA<WebNoAnswer>());
      api.connectionClosed(1003);
      for (var i = 0; i < 5; i++) {
        expect(await _get(api, path, 1010 + i), isA<WebMedia>());
      }
      expect((api.state['images'], api.state['info']), (5, 0));
      final header = http.apiBlock(bytes.length, 'image/jpeg');
      Future<http.Client> open() async {
        final client = await http.Client.connect(daemon.port);
        addTearDown(client.drop);
        client.send(http.get(path, headers: 'Connection: close\r\n'));
        return client;
      }

      final slotless = await open();
      expect(
        await slotless.untilLength(header.length + 163840),
        startsWith(header),
      );
      await Future<void>.delayed(const Duration(milliseconds: 5));
      expect(slotless.length, header.length + 163840);
      expect(slotless.ended, isFalse);
      expect((api.state['images'], api.state['info']), (6, 0));
      // A transfer that finds its slot goes on to the end.
      api.connectionClosed(1010);
      final tracked = await open();
      expect(latin1.encode(await tracked.untilEnded()), [
        ...latin1.encode(header),
        ...bytes,
      ]);
      expect(slotless.length, header.length + 163840);
    });
  });

  test(
    'an imported file deleted from disk is missing, not unreadable',
    () async {
      final temporary = Directory.systemTemp.createTempSync('gr2-photos-');
      addTearDown(() => temporary.deleteSync(recursive: true));
      final folder = Directory('${temporary.path}/100RICOH')..createSync();
      final fields = ExifFields(
        width: 640,
        height: 480,
        dateTime: DateTime(2026),
      );
      final files = {
        'R0010001.JPG': generateJpegFile(
          fileName: 'R0010001.JPG',
          fields: fields,
          options: _media,
        ),
        'R0010002.DNG': generateDngFile(
          fileName: 'R0010002.DNG',
          fields: fields,
          options: _media,
        ),
        'R0010003.MOV': movieClip,
      };
      for (final MapEntry(:key, :value) in files.entries) {
        File('${folder.path}/$key').writeAsBytesSync(value);
      }
      final imported = Gr2Camera(
        recorder: const GeneratedCaptureRecorder(options: _media),
        clock: () => DateTime(2026, 11, 19, 12),
      );
      populateDirectoryCard(
        imported.storages.internal,
        temporary.path,
        options: _media,
        report: (_) {},
      );
      final importedApi = Gr2WebApi(
        imported,
        options: const WebApiOptions(media: _media),
      );
      addTearDown(() async {
        await importedApi.close();
        await imported.dispose();
      });
      final count = imported.storages.database.count;
      expect(
        await _get(importedApi, '/v1/photos/100RICOH/R0010003.MOV/info', 1),
        isA<WebJson>(),
      );
      importedApi.connectionClosed(1);
      for (final name in files.keys) {
        File('${folder.path}/$name').deleteSync();
      }
      var connection = 2;
      final paths = [
        for (final name in files.keys) ...[
          for (final size in ['full', 'view', 'thumb'])
            '/v1/photos/100RICOH/$name?size=$size',
          '/v1/photos/100RICOH/$name/info',
        ],
      ];
      for (final path in paths) {
        final answer = await _get(importedApi, path, connection);
        expect(answer, isA<WebStatusPage>(), reason: path);
        expect((answer as WebStatusPage).page, WebPage.notFound);
        expect(importedApi.state['images'], 0, reason: path);
        expect(importedApi.state['info'], 0, reason: path);
        importedApi.connectionClosed(connection++);
      }
      expect(imported.storages.database.count, count);
      // A file that is there but cannot be read still closes silently.
      Directory('${folder.path}/R0010001.JPG').createSync();
      for (final suffix in ['', '/info']) {
        final path = '/v1/photos/100RICOH/R0010001.JPG$suffix';
        expect(
          await _get(importedApi, path, connection),
          isA<WebHangUp>(),
          reason: path,
        );
        expect(importedApi.state['images'], 0, reason: path);
        expect(importedApi.state['info'], 0, reason: path);
        importedApi.connectionClosed(connection++);
      }
    },
  );

  for (final imported in [false, true]) {
    test('a removed card ends a transfer at its next piece; '
        'imported=$imported', () async {
      final card = StorageMedium(capacityBytes: 1 << 30);
      if (imported) {
        final temporary = Directory.systemTemp.createTempSync('gr2-photos-');
        addTearDown(() => temporary.deleteSync(recursive: true));
        final folder = Directory('${temporary.path}/100RICOH')..createSync();
        File('${folder.path}/R0010001.JPG').writeAsBytesSync(
          generateJpegFile(
            fileName: 'R0010001.JPG',
            fields: ExifFields(
              width: 640,
              height: 480,
              dateTime: DateTime(2026),
            ),
            options: _media,
          ),
        );
        populateDirectoryCard(
          card,
          temporary.path,
          options: _media,
          report: (_) {},
        );
      } else {
        populateGeneratedCard(card, count: 1, options: _media);
      }
      camera.storages.insertCard(card);
      while (!camera.storages.databaseReady) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      final row = camera.storages.database.objects.single;
      final file = row.files[DcfFileKind.jpeg]!;
      final bytes = file.read(0, file.length);
      expect(bytes.length, greaterThan(2048));
      final daemon = Gr2Httpd(
        _RemovesCardBeforeLaterPieces(api, camera.storages),
        options: const Gr2HttpdOptions(mediaPieceSize: 1024),
        runsClock: false,
      );
      await daemon.start(InternetAddress.loopbackIPv4, 0);
      addTearDown(daemon.stop);
      final client = await http.Client.connect(daemon.port);
      addTearDown(client.drop);
      client.send(
        http.get(
          '/v1/photos/${row.dirName}/${row.fileName(DcfFileKind.jpeg)}',
          headers: 'Connection: close\r\n',
        ),
      );
      // The bytes are still at hand, but the loader's existence test finds
      // no file once its medium has gone: -2, the 404 page after the piece
      // sent, and the failed load releases the transfer.
      expect(
        await client.untilEnded(),
        '${http.apiBlock(bytes.length, 'image/jpeg')}'
        '${latin1.decode(bytes.sublist(0, 1024))}'
        '${http.page('404 Not Found')}',
      );
      expect(camera.storages.card, isNull);
      expect(cardFileExists(file), isTrue);
      for (var i = 0; i < 50 && api.state['images'] != 0; i++) {
        await pumpEventQueue();
      }
      expect((api.state['images'], api.state['info']), (0, 0));
    });
  }

  // \[design\] The file is bound at admission: one a capture stores between
  // admission and load is not found, and the missing file still fails in
  // the loader (the 404 page after counting), as one never stored does.
  for (final info in [false, true]) {
    for (final stored in [true, false]) {
      test('a named ${info ? '/info ' : ''}request whose file is missing '
          'at admission${stored ? ' but stored before its load' : ''}', () {
        fakeAsync((async) {
          final camera = Gr2Camera(
            recorder: const GeneratedCaptureRecorder(options: _media),
            options: const CameraOptions(mountDuration: Duration.zero),
          );
          final photos = WebPhotos(camera);
          final uri = '/v1/photos/100RICOH/R0010001.JPG${info ? '/info' : ''}';
          WebPhotoLoad admit(int connection) {
            final route = matchRoute(WebMethod.get.token, uri)!;
            return photos.handle(
              WebRequest(
                connection: connection,
                method: WebMethod.get,
                uri: uri,
                body: Uint8List(0),
              ),
              route,
              parseParameters(route, uri),
            ) as WebPhotoLoad;
          }

          expect(camera.storages.database.count, 0);
          final pending = admit(1);
          if (stored) {
            camera.capture.post(IntMessage.release);
            // The default CameraOptions focus (300 ms), shutter lag
            // (50 ms), exposure (200 ms) and store (800 ms) add up to
            // 1.35 s, so the picture is stored within 2 s.
            async.elapse(const Duration(seconds: 2));
            final row = camera.storages.database.objects.single;
            expect(
              '${row.dirName}/${row.fileName(DcfFileKind.jpeg)}',
              '100RICOH/R0010001.JPG',
            );
          }
          expect((photos.images, photos.info), info ? (0, 1) : (1, 0));
          final answer = pending.load()();
          expect((answer as WebStatusPage).page, WebPage.notFound);
          expect((photos.images, photos.info), (0, 0));
          photos.reset();
          unawaited(camera.dispose());
          async.flushMicrotasks();
        });
      });
    }
  }

  test('named info repeats the requested suffix and prefix', () async {
    final row = camera.storages.database.objects.firstWhere(
      (object) => object.primaryKind == DcfFileKind.jpeg,
    );
    final dir = row.dirName;
    final file = row.fileName(DcfFileKind.jpeg);
    final canonical =
        (await _get(api, '/v1/photos/$dir/$file/info', 1) as WebJson).text;
    api.connectionClosed(1);
    expect(canonical, contains('"dir" : "$dir",\n"file" : "$file",\n'));
    final mixedDir = '${dir.substring(0, 4)}${dir.substring(4).toLowerCase()}';
    final mixedFile =
        '${file.substring(0, 1).toLowerCase()}${file.substring(1, 9)}jPg';
    final named = await _get(api, '/v1/photos/$mixedDir/$mixedFile/info', 2);
    api.connectionClosed(2);
    expect(
      (named as WebJson).text,
      canonical.replaceFirst(
        '"dir" : "$dir",\n"file" : "$file",\n',
        '"dir" : "$mixedDir",\n"file" : "${mixedFile.substring(0, 9)}JPG",\n',
      ),
    );
    expect(named.text, isNot(canonical));
    final index = await _get(api, '/v1/photos/latest/info', 3) as WebJson;
    final latest = camera.storages.database.latest!;
    expect(
      index.text,
      contains(
        '"dir" : "${latest.dirName}",\n'
        '"file" : "${latest.fileName(latest.primaryKind)}"',
      ),
    );
  });

  test('raw daemon exact ping, list, info and OPTIONS', () async {
    final daemon = Gr2Httpd(api, runsClock: false);
    await daemon.start(InternetAddress.loopbackIPv4, 0);
    addTearDown(daemon.stop);
    Future<String> exchange(String request) async {
      final client = await http.Client.connect(daemon.port);
      addTearDown(client.drop);
      client.send(request);
      return await client.untilEnded();
    }

    const ping =
        '{\n"errCode" : 200,\n"errMsg" : "OK",\n'
        '"datetime" : "2026-11-19T12:00:00"\n}';
    expect(
      await exchange(http.get('/v1/ping', headers: 'Connection: close\r\n')),
      '${http.apiBlock(ping.length, 'application/json')}$ping',
    );
    final row = camera.storages.database.objects.first;
    for (final uri in [
      '/v1/photos',
      '/v1/photos/${row.dirName}/${row.fileName(DcfFileKind.jpeg)}/info',
    ]) {
      final expected = await _get(api, uri, 999) as WebJson;
      api.connectionClosed(999);
      expect(
        await exchange(http.get(uri, headers: 'Connection: close\r\n')),
        '${http.apiBlock(expected.text.length, 'application/json')}'
        '${expected.text}',
      );
    }
    final options = await exchange(
      'OPTIONS /v1/params/device HTTP/1.1\r\n'
      'Host: 192.168.0.1\r\nConnection: close\r\n\r\n',
    );
    expect(
      options,
      'HTTP/1.1 200 OK\r\nServer: server\r\n${http.noCache}'
      'Access-Control-Allow-Origin: ${http.origin}\r\n'
      'Access-Control-Allow-Methods: PUT\r\nAccess-Control-Max-Age: 1728000\r\n'
      'Connection: close\r\nContent-Length:0\r\n\r\n',
    );
  });

  // FUN_a02bb31a prints `Content-Type: image/x-adobe-dng` for a DNG
  // (research/protocol/gr2-http-api.md §2.3).
  test('raw daemon full-size DNG download', () async {
    final daemon = Gr2Httpd(api, runsClock: false);
    await daemon.start(InternetAddress.loopbackIPv4, 0);
    addTearDown(daemon.stop);
    final row = camera.storages.database.objects.firstWhere(
      (object) => object.primaryKind == DcfFileKind.dng,
    );
    final file = row.files[DcfFileKind.dng]!;
    final bytes = file.read(0, file.length);
    final client = await http.Client.connect(daemon.port);
    addTearDown(client.drop);
    client.send(
      http.get(
        '/v1/photos/${row.dirName}/${row.fileName(DcfFileKind.dng)}',
        headers: 'Connection: close\r\n',
      ),
    );
    expect(latin1.encode(await client.untilEnded()), [
      ...latin1.encode(http.apiBlock(bytes.length, 'image/x-adobe-dng')),
      ...bytes,
    ]);
  });
}

/// Takes the card out just before every piece after the first.
final class _RemovesCardBeforeLaterPieces implements WebApp {
  new(this.api, this.storages);

  final Gr2WebApi api;
  final Storages storages;

  @override
  String get allowOrigin => api.allowOrigin;

  @override
  void attach(WebHost host) => api.attach(host);

  @override
  void connectionClosed(int connection) => api.connectionClosed(connection);

  @override
  WebAnswer handle(WebRequest request) {
    final answer = api.handle(request);
    if (answer is! WebLoad) return answer;
    return WebLoad(
      answer.loaded.then<WebAnswer Function()>(
        (deliver) => () {
          final delivered = deliver();
          if (delivered is! WebMedia) return delivered;
          return WebMedia(
            type: delivered.type,
            length: delivered.length,
            first: delivered.first,
            onReadFailed: delivered.onReadFailed,
            read: (offset, count) {
              storages.removeCard();
              return delivered.read(offset, count);
            },
          );
        },
      ),
    );
  }
}

/// Holds each photo load until the test releases it, and reports when its
/// request was admitted, what its delivery gave and when its connection
/// closed, by request URI.
final class _HeldLoads implements WebApp {
  new(this.api);

  final Gr2WebApi api;
  final _admitted = <String, Completer<void>>{};
  final _held = <String, Completer<void>>{};
  final _delivered = <String, Completer<WebAnswer>>{};
  final _closed = <String, Completer<void>>{};
  final _uris = <int, String>{};

  static Completer<T> _slot<T>(Map<String, Completer<T>> map, String uri) =>
      map.putIfAbsent(uri, Completer<T>.new);

  Future<void> admitted(String uri) => _slot(_admitted, uri).future;

  void release(String uri) => _slot(_held, uri).complete();

  Future<WebAnswer> delivered(String uri) => _slot(_delivered, uri).future;

  Future<void> closed(String uri) => _slot(_closed, uri).future;

  @override
  String get allowOrigin => api.allowOrigin;

  @override
  void attach(WebHost host) => api.attach(host);

  @override
  void connectionClosed(int connection) {
    api.connectionClosed(connection);
    final uri = _uris[connection];
    if (uri == null) return;
    final closed = _slot(_closed, uri);
    if (!closed.isCompleted) closed.complete();
  }

  @override
  WebAnswer handle(WebRequest request) {
    final uri = request.uri;
    _uris[request.connection] = uri;
    final answer = api.handle(request);
    _slot(_admitted, uri).complete();
    if (answer is! WebLoad) {
      _slot(_delivered, uri).complete(answer);
      return answer;
    }
    return WebLoad(
      _slot(_held, uri).future
          .then((_) => answer.loaded)
          .then<WebAnswer Function()>(
            (deliver) => () {
              final delivered = deliver();
              _slot(_delivered, uri).complete(delivered);
              return delivered;
            },
          ),
    );
  }
}

final class _Unreadable implements DcfByteSource {
  @override
  int get length => throw const ByteSourceException('unreadable');

  @override
  Uint8List read(int start, int end) =>
      throw const ByteSourceException('unreadable');
}

/// The bytes of [bytes] for the first read; every later read fails.
final class _FailsAfterFirstRead implements DcfByteSource {
  new(this.bytes);

  final Uint8List bytes;
  var _reads = 0;

  @override
  int get length => bytes.length;

  @override
  Uint8List read(int start, int end) {
    if (_reads++ > 0) throw const ByteSourceException('gone');
    return Uint8List.sublistView(bytes, start, end);
  }
}
