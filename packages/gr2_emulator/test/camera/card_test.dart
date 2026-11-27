import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:gr2_emulator/src/camera/card.dart';
import 'package:gr2_emulator/src/camera/options.dart';
import 'package:gr2_emulator/src/camera/property.dart';
import 'package:test/test.dart';

int _id(int dir, int file) => dir << 16 | file;

DcfObject _object(
  int dir,
  int file, {
  int imgs = 1,
  String prefix = 'R000',
  String suffix = 'RICOH',
}) => DcfObject(
  fileId: _id(dir, file),
  dirSuffix: suffix,
  prefix: prefix,
  imgs: imgs,
);

List<int> _ids(List<DcfObject> rows) => [for (final row in rows) row.fileId];

void main() {
  group('DcfObject', () {
    test('names and bits', () {
      final pair = _object(100, 1, imgs: 5, prefix: 'R001');
      expect(pair.dirName, '100RICOH');
      expect(pair.fileName(DcfFileKind.jpeg), 'R0010001.JPG');
      expect(pair.fileName(DcfFileKind.dng), 'R0010001.DNG');
      expect(pair.has(DcfFileKind.jpeg), isTrue);
      expect(pair.has(DcfFileKind.dng), isTrue);
      expect(pair.has(DcfFileKind.movie), isFalse);
      expect(pair.primaryKind, DcfFileKind.jpeg);
      expect(_object(100, 2, imgs: 4).primaryKind, DcfFileKind.dng);
      expect(_object(100, 3, imgs: 0x10).primaryKind, DcfFileKind.movie);
    });

    test('a memory byte source hands out ranges', () {
      final source = MemoryByteSource(Uint8List.fromList([1, 2, 3, 4]));
      expect(source.length, 4);
      expect(source.read(1, 3), [2, 3]);
      expect(MemoryByteSource.empty().length, 0);
    });
  });

  group('DcfDatabase', () {
    late DcfDatabase database;

    setUp(() {
      database = DcfDatabase()
        ..add(_object(100, 1))
        ..add(_object(100, 2, imgs: 5))
        ..add(_object(101, 1, imgs: 0x10))
        ..scan();
    });

    test('ascending and descending lists, a pair is one row', () {
      expect(_ids(database.list()), [_id(100, 1), _id(100, 2), _id(101, 1)]);
      expect(_ids(database.list(order: DcfOrder.descending)), [
        _id(101, 1),
        _id(100, 2),
        _id(100, 1),
      ]);
      expect(database.list()[1].imgs, 5);
    });

    test('after is exclusive and limit cuts after ordering', () {
      expect(_ids(database.list(after: _id(100, 1))), [
        _id(100, 2),
        _id(101, 1),
      ]);
      expect(_ids(database.list(limit: 2)), [_id(100, 1), _id(100, 2)]);
      expect(_ids(database.list(order: DcfOrder.descending, limit: 2)), [
        _id(101, 1),
        _id(100, 2),
      ]);
      expect(database.list(limit: 0), hasLength(3));
      expect(database.list(after: _id(101, 1)), isEmpty);
    });

    test('limit 0 and limits over 3000 mean 3000', () {
      final big = DcfDatabase();
      for (var file = 1; file <= 3001; file++) {
        big.add(_object(100, file));
      }
      expect(big.list(limit: 0), hasLength(3000));
      expect(big.list(limit: 5000), hasLength(3000));
      expect(big.list().last.fileId, _id(100, 3000));
    });

    test('with U set, ascending stops below it', () {
      database.add(_object(101, 5));
      final rows = database.list(upperBound: _id(101, 3));
      expect(_ids(rows), [_id(100, 1), _id(100, 2), _id(101, 1)]);
    });

    test('with U set, descending uses the swapped bounds', () {
      database.add(_object(101, 5));
      final swapped = database.list(
        order: DcfOrder.descending,
        upperBound: _id(101, 3),
      );
      expect(swapped, isEmpty, reason: 'fileid > U AND fileid < 0x640000');
      final above = database.list(
        order: DcfOrder.descending,
        after: _id(101, 9),
        upperBound: _id(101, 3),
      );
      expect(_ids(above), [_id(101, 5)]);
    });

    test('an empty database lists nothing', () {
      final empty = DcfDatabase();
      expect(empty.list(), isEmpty);
      expect(empty.list(order: DcfOrder.descending), isEmpty);
      expect(empty.latest, isNull);
    });

    test('lookup by name ignores case and needs the file kind', () {
      DcfObject? find(String suffix, String prefix, DcfFileKind kind) =>
          database.byName(
            dirNumber: 100,
            dirSuffix: suffix,
            prefix: prefix,
            fileNumber: 2,
            kind: kind,
          );
      expect(find('RICOH', 'R000', DcfFileKind.dng)?.fileId, _id(100, 2));
      expect(find('ricoh', 'r000', DcfFileKind.jpeg)?.fileId, _id(100, 2));
      expect(find('RICOH', 'R000', DcfFileKind.movie), isNull);
      expect(find('OTHER', 'R000', DcfFileKind.jpeg), isNull);
      expect(find('RICOH', 'R001', DcfFileKind.jpeg), isNull);
    });

    test('file numbers count up and roll over into the next directory', () {
      expect(database.latestFileId, _id(101, 1));
      expect(database.allocate(), _id(101, 2));
      final full = DcfDatabase()
        ..add(_object(100, 9998))
        ..scan();
      expect(full.allocate(), _id(100, 9999));
      expect(full.allocate(), _id(101, 1));
      expect(full.latestFileId, _id(101, 1));
    });

    test('an empty medium starts at 100-0001; 999-9999 is the end', () {
      expect(DcfDatabase().allocate(), _id(100, 1));
      final last = DcfDatabase()
        ..add(_object(999, 9999))
        ..scan();
      expect(last.allocate(), isNull);
      expect(last.latestFileId, _id(999, 9999));
    });

    test('a directory of another suffix moves numbering on', () {
      final foreign = DcfDatabase()
        ..add(_object(100, 1, suffix: 'ABCDE'))
        ..scan();
      expect(foreign.allocate(), _id(101, 2));
      expect(foreign.allocate(), _id(101, 3));
      final lower = DcfDatabase()
        ..add(_object(100, 1, suffix: 'ricoh'))
        ..scan();
      expect(lower.allocate(), _id(100, 2));
      final top = DcfDatabase()
        ..add(_object(999, 5, suffix: 'ABCDE'))
        ..scan();
      expect(top.allocate(), isNull);
    });

    test('latest is the row of the newest number, once registered', () {
      expect(database.latest?.fileId, _id(101, 1));
      final id = database.allocate()!;
      expect(database.latest, isNull);
      database.register(
        id,
        DcfFileKind.jpeg,
        MemoryByteSource.empty(),
        () => _object(101, 2, imgs: 0),
      );
      expect(database.latest?.fileId, id);
      expect(database.latest?.imgs, 1);
      database.register(
        id,
        DcfFileKind.dng,
        MemoryByteSource.empty(),
        () => fail('the row exists'),
      );
      expect(database.latest?.imgs, 5);
      expect(database.count, 4);
    });
  });

  group('Storages', () {
    late PropertyStore properties;

    setUp(() => properties = PropertyStore());

    StorageMedium card({int megabytes = 1024}) {
      final medium = StorageMedium(capacityBytes: megabytes * 1024 * 1024);
      medium.database
        ..add(_object(100, 1))
        ..add(_object(100, 2, imgs: 5))
        ..add(_object(101, 1, imgs: 0x10));
      return medium;
    }

    test('without a card the internal memory is in use and empty', () {
      fakeAsync((async) {
        final storages = Storages(properties, const CameraOptions());
        expect(storages.databaseReady, isTrue);
        expect(storages.card, isNull);
        expect(storages.active, same(storages.internal));
        expect(properties.get(Gr2Property.media), Media.internal);
        expect(storages.database.count, 0);
        expect(storages.list(), isEmpty);
        expect(storages.list(order: DcfOrder.descending), isEmpty);
        expect(storages.database.latest, isNull);
        expect(storages.refusal, isNull);
        // 54 MB of internal memory in 8 MB frames.
        expect(properties.get(Gr2Property.remainingFrame), 6);
      });
    });

    test('a card mounts after the mount time; not ready meanwhile', () {
      fakeAsync((async) {
        final storages = Storages(properties, const CameraOptions())
          ..insertCard(card());
        expect(storages.databaseReady, isFalse);
        expect(storages.refusal, StoreRefusal.notReady);
        async.elapse(const Duration(milliseconds: 499));
        expect(storages.databaseReady, isFalse);
        async.elapse(const Duration(milliseconds: 1));
        expect(storages.databaseReady, isTrue);
        expect(properties.get(Gr2Property.media), Media.card);
        expect(storages.database.count, 3);
        expect(properties.get(Gr2Property.remainingFrame), 128);
        expect(storages.database.latest?.fileId, _id(101, 1));

        storages.removeCard();
        expect(storages.databaseReady, isFalse);
        async.elapse(const Duration(milliseconds: 500));
        expect(properties.get(Gr2Property.media), Media.internal);
        expect(storages.database.count, 0);
        expect(storages.list(), isEmpty);
      });
    });

    void registerNext(Storages storages) {
      final id = storages.allocateFileId()!;
      storages.register(
        id,
        DcfFileKind.jpeg,
        MemoryByteSource.empty(),
        create: () => _object(id >> 16, id & 0xffff, imgs: 0),
        countedBytes: 8 * 1024 * 1024,
      );
    }

    test('a registered file sets U; descending then lists nothing', () {
      fakeAsync((async) {
        final storages = Storages(properties, const CameraOptions())
          ..insertCard(card());
        async.elapse(const Duration(milliseconds: 500));
        expect(storages.upperBound, 0);
        expect(storages.list(order: DcfOrder.descending), hasLength(3));

        registerNext(storages);
        expect(storages.upperBound, _id(101, 3));
        expect(storages.database.count, 4);
        expect(properties.get(Gr2Property.remainingFrame), 127);
        expect(storages.database.latest?.fileId, _id(101, 2));
        expect(_ids(storages.list()), [
          _id(100, 1),
          _id(100, 2),
          _id(101, 1),
          _id(101, 2),
        ]);
        expect(storages.list(order: DcfOrder.descending), isEmpty);

        storages.resetUpperBound();
        expect(storages.list(order: DcfOrder.descending), hasLength(4));
      });
    });

    test('U after file 9999 is file 1 of the next directory', () {
      fakeAsync((async) {
        final medium = StorageMedium(capacityBytes: 1 << 30);
        medium.database.add(_object(100, 9998));
        final storages = Storages(properties, const CameraOptions())
          ..insertCard(medium);
        async.elapse(const Duration(milliseconds: 500));
        expect(storages.filePrefix, 'R001');
        registerNext(storages);
        expect(storages.upperBound, _id(101, 1));
        registerNext(storages);
        expect(storages.database.latest?.fileId, _id(101, 1));
        expect(storages.database.directorySuffix, 'RICOH');
        expect(storages.upperBound, _id(101, 2));
      });
    });

    test('unreserved registration cannot consume reserved capacity', () {
      final storages = Storages(
        properties,
        const CameraOptions(),
        internalCapacityBytes: 100,
      );
      final reservation = storages.reserve(100)!;
      expect(
        () => storages.register(
          _id(100, 1),
          DcfFileKind.jpeg,
          MemoryByteSource.empty(),
          create: () => _object(100, 1),
          countedBytes: 1,
        ),
        throwsA(isA<StorageWriteException>()),
      );
      expect(storages.database.count, 0);
      storages.release(reservation);
      expect(storages.active.freeBytes, 100);
      expect(
        () => storages.register(
          _id(100, 1),
          DcfFileKind.jpeg,
          MemoryByteSource.empty(),
          create: () => _object(100, 1),
          countedBytes: -1,
        ),
        throwsRangeError,
      );
      expect(storages.active.usedBytes, 0);
      storages.dispose();
    });

    test('write protection, a full card and used-up numbers refuse', () {
      fakeAsync((async) {
        final storages = Storages(properties, const CameraOptions())
          ..insertCard(card(megabytes: 20));
        async.elapse(const Duration(milliseconds: 500));
        expect(storages.remainingFrames, 2);
        expect(storages.refusal, isNull);

        storages.setCardWriteProtected(protected: true);
        expect(properties.get(Gr2Property.mediaProtect), 1);
        expect(storages.refusal, StoreRefusal.writeProtected);
        storages.setCardWriteProtected(protected: false);

        properties.set(Gr2Property.pictSize, PictSize.rawJpeg);
        expect(storages.frameBytes, 28 * 1024 * 1024);
        expect(storages.refusal, StoreRefusal.full);
        properties.set(Gr2Property.pictSize, PictSize.raw);
        expect(storages.remainingFrames, 1);
        properties.set(Gr2Property.pictSize, PictSize.large);

        storages.database.latestFileId = _id(999, 9999);
        expect(storages.refusal, StoreRefusal.numbersExhausted);
        expect(storages.allocateFileId(), isNull);
      });
    });
  });
}
