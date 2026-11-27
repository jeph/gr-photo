import 'dart:convert';
import 'dart:typed_data';

import 'package:gr2_emulator/src/camera/camera.dart';
import 'package:gr2_emulator/src/camera/card.dart';
import 'package:gr2_emulator/src/card_content/card_content.dart';
import 'package:gr2_emulator/src/httpd/web_app.dart';
import 'package:gr2_emulator/src/media/media.dart' hide MemoryByteSource;
import 'package:gr2_emulator/src/webapi/web_api.dart';
import 'package:gr2_emulator/src/webapi/web_api_options.dart';
import 'package:test/test.dart';

int _id(int dir, int file) => dir << 16 | file;

DcfObject _object(int fileId) => DcfObject(
  fileId: fileId,
  dirSuffix: 'RICOH',
  prefix: 'R001',
  imgs: DcfFileKind.jpeg.bit,
);

List<int> _ids(Iterable<DcfObject> rows) => [
  for (final row in rows) row.fileId,
];

/// A database whose rows were inserted in the order of [ids].
DcfDatabase _database(Iterable<int> ids) {
  final database = DcfDatabase();
  for (final id in ids) {
    database.add(_object(id));
  }
  return database..scan();
}

/// Every row of `/v1/photos` in ascending order, paged with `after`.
List<int> _listed(DcfDatabase database) {
  final listed = <int>[];
  var after = DcfDatabase.defaultAfter;
  while (true) {
    final page = database.list(after: after);
    if (page.isEmpty) return listed;
    listed.addAll(_ids(page));
    after = page.last.fileId;
  }
}

const _media = MediaOptions(
  fullSizeDivisor: 128,
  viewLongEdge: 32,
  dngPreviewLongEdge: 32,
  movieViewLongEdge: 32,
  thumbnailWidth: 16,
  thumbnailHeight: 12,
);

Future<WebAnswer> _get(Gr2WebApi api, String path, int connection) async {
  final answer = api.handle(
    WebRequest(
      connection: connection,
      method: WebMethod.get,
      uri: path,
      body: Uint8List(0),
    ),
  );
  return answer is WebLoad ? (await answer.loaded)() : answer;
}

void main() {
  group('the 9999-row database (FUN_a02a4dc0)', () {
    test('a full database drops its oldest-inserted row for a higher file', () {
      final database = _database([
        for (var file = 2; file <= DcfDatabase.maxRows; file++) _id(100, file),
        _id(100, 1),
      ]);
      expect(database.count, DcfDatabase.maxRows);

      database.add(_object(_id(101, 1)));
      expect(database.count, DcfDatabase.maxRows);
      expect(database.objects.first.fileId, _id(100, 3));
      expect(database.objects.last.fileId, _id(101, 1));
      expect(_listed(database).first, _id(100, 1));
      expect(_listed(database), isNot(contains(_id(100, 2))));
      expect(database.byFileId(_id(100, 2)), isNotNull);
    });

    test('a file numbered below the oldest row gets no row', () {
      final database = _database([
        for (var file = 1; file <= DcfDatabase.maxRows; file++) _id(101, file),
      ]);
      final low = _object(_id(100, 7));
      database
        ..add(low)
        ..scan();
      expect(database.count, DcfDatabase.maxRows);
      expect(database.objects.first.fileId, _id(101, 1));
      expect(_listed(database), isNot(contains(_id(100, 7))));
      expect(
        database.byName(
          dirNumber: 100,
          dirSuffix: 'RICOH',
          prefix: 'R001',
          fileNumber: 7,
          kind: DcfFileKind.jpeg,
        ),
        same(low),
      );
    });

    test('a capture into a full database drops the oldest-inserted row', () {
      final database = _database([
        for (var file = 2; file <= DcfDatabase.maxRows; file++) _id(100, file),
        _id(100, 1),
      ]);
      final source = MemoryByteSource(Uint8List.fromList([0xff, 0xd8]));
      final shot = database.register(
        _id(101, 1),
        DcfFileKind.jpeg,
        source,
        () => _object(_id(101, 1)),
      );
      expect(database.count, DcfDatabase.maxRows);
      expect(database.objects.last, same(shot));
      expect(database.objects.first.fileId, _id(100, 3));
      expect(_ids(database.list(limit: 2)), [_id(100, 1), _id(100, 3)]);

      final skipped = database.register(
        _id(100, 2),
        DcfFileKind.dng,
        source,
        () => fail('the file is already on the medium'),
      );
      expect(skipped.has(DcfFileKind.dng), isTrue);
      expect(database.count, DcfDatabase.maxRows);
      expect(_listed(database), isNot(contains(_id(100, 2))));
    });

    test(
      'a mount of 10,001 generated files keeps 9999 rows by insertion',
      () async {
        final camera = Gr2Camera(
          recorder: const GeneratedCaptureRecorder(options: _media),
          clock: () => DateTime(2026, 11, 19, 12),
        );
        final database = camera.storages.internal.database;
        populateGeneratedCard(
          camera.storages.internal,
          count: 10001,
          options: _media,
        );
        final api = Gr2WebApi(
          camera,
          options: const WebApiOptions(
            media: _media,
            liveViewWidth: 32,
            liveViewHeight: 24,
          ),
        );
        addTearDown(() async {
          await api.close();
          await camera.dispose();
        });

        // The generator alternates 100RICOH and 101RICOH: 101-5000 drops
        // 100-0001, then 100-5001 lies below the oldest row, 101-0001.
        expect(database.count, DcfDatabase.maxRows);
        expect(database.objects.first.fileId, _id(101, 1));
        expect(database.objects.last.fileId, _id(101, 5000));
        expect(_listed(database), [
          for (var file = 2; file <= 5000; file++) _id(100, file),
          for (var file = 1; file <= 5000; file++) _id(101, file),
        ]);
        expect(database.latest?.fileId, _id(101, 5000));

        final list = await _get(api, '/v1/photos?limit=1', 1) as WebJson;
        final dirs = (jsonDecode(list.text) as Map<String, Object?>)['dirs'];
        expect(dirs, [
          {
            'name': '100RICOH',
            'files': ['R0010002.JPG', 'R0010002.DNG'],
          },
        ]);
        api.connectionClosed(1);

        var connection = 2;
        for (final file in [1, 5001]) {
          final dropped = database.byFileId(_id(100, file))!;
          final kind = dropped.primaryKind;
          final path = '/v1/photos/100RICOH/${dropped.fileName(kind)}';
          final answer = await _get(api, path, connection) as WebMedia;
          expect(answer.length, greaterThan(0), reason: path);
          api.connectionClosed(connection++);
        }
      },
    );
  });
}
