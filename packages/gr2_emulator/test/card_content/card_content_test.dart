import 'dart:io';
import 'dart:typed_data';

import 'package:gr2_emulator/src/camera/capture.dart';
import 'package:gr2_emulator/src/camera/card.dart' hide MemoryByteSource;
import 'package:gr2_emulator/src/card_content/card_content.dart';
import 'package:gr2_emulator/src/media/media.dart';
import 'package:gr2_emulator/src/wire/exposure_values.dart';
import 'package:test/test.dart';

import '../media/support/baseline_decoder.dart';

const _small = MediaOptions(
  fullSizeDivisor: 64,
  viewLongEdge: 64,
  dngPreviewLongEdge: 64,
  movieViewLongEdge: 64,
  thumbnailWidth: 32,
  thumbnailHeight: 24,
);

void main() {
  test('generatedCardBytes is what populating the card counts', () {
    const mib = 1024 * 1024;
    expect(generatedCardBytes(0), 0);
    expect(generatedCardBytes(4), 82 * mib);
    for (final count in [1, 2, 3, 5, 7, 1700]) {
      final medium = StorageMedium(capacityBytes: 0);
      populateGeneratedCard(medium, count: count, options: _small);
      expect(medium.usedBytes, generatedCardBytes(count), reason: '$count');
    }
    expect(() => generatedCardBytes(-1), throwsRangeError);
  });

  test('listing and free-space accounting do not encode fixture files', () {
    final medium = StorageMedium(capacityBytes: 1024 * 1024 * 1024);
    populateGeneratedCard(medium, options: _small);
    expect(medium.database.count, 8);
    expect(medium.database.objects.map((o) => o.dirName).toSet(), {
      '100RICOH',
      '101RICOH',
    });
    expect(medium.database.objects.map((o) => o.imgs), [
      1,
      4,
      5,
      16,
      1,
      4,
      5,
      16,
    ]);
    expect(medium.freeBytes, 1024 * 1024 * 1024 - 164 * 1024 * 1024);
    for (final object in medium.database.objects) {
      for (final file in object.files.values) {
        expect((mediaSource(file) as LazyByteSource).isMaterialized, isFalse);
      }
    }
    final first = mediaSource(
      medium.database.objects.first.files.values.first,
    ) as LazyByteSource;
    final header = first.read(0, 32);
    expect(first.isMaterialized, isTrue);
    expect(header.take(2), [0xff, 0xd8]);
    expect(first.read(0, 32), orderedEquals(header));
    expect(first.read(0, 32).buffer, header.buffer);
    expect(
      (mediaSource(
        medium.database.objects[1].files.values.first,
      ) as LazyByteSource).isMaterialized,
      isFalse,
    );
  });

  test('generated files share one bounded cache and regenerate equal', () {
    final cache = GeneratedBytesCache(budgetBytes: 64 * 1024);
    final medium = StorageMedium(capacityBytes: 1024 * 1024 * 1024);
    populateGeneratedCard(medium, options: _small, cache: cache);
    final files = [
      for (final object in medium.database.objects)
        for (final entry in object.files.entries) (entry.key, entry.value),
    ];
    final first = [
      for (final (_, file) in files)
        Uint8List.fromList(file.read(0, file.length)),
    ];
    expect(
      first.fold(0, (sum, file) => sum + file.length),
      greaterThan(cache.budgetBytes),
    );
    for (final (index, (kind, file)) in files.indexed) {
      expect(cache.heldBytes, lessThanOrEqualTo(cache.budgetBytes));
      expect(file.read(0, file.length), first[index], reason: '$kind');
    }
    final movie = files.indexWhere((file) => file.$1 == DcfFileKind.movie);
    final view = cardAsset(
      files[movie].$2,
      DcfFileKind.movie,
    ).part(MediaPart.view).valueOrNull!;
    expect(view.read(0, 2), [0xff, 0xd8]);
  });

  test('generated pictures carry the metadata /info reads', () {
    final medium = StorageMedium(capacityBytes: 0);
    populateGeneratedCard(medium, count: 4, options: _small);
    // JPEG, DNG, the pair (JPEG first) and a movie, alternating 100RICOH
    // and 101RICOH, a minute apart from 12:00 on 2 January 2020. A movie
    // has no shot metadata, so its /info fields are empty; its 640x360
    // shape shows in its view.
    const stills = [
      (orientation: 1, fNumber: 28, iso: 100),
      (orientation: 6, fNumber: 32, iso: 200),
      (orientation: 3, fNumber: 35, iso: 400),
    ];
    DcfObject object(int i) => medium.database.objects.firstWhere(
      (object) => object.fileId == (100 + i % 2) << 16 | (i ~/ 2 + 1),
    );
    final movie = object(3);
    expect(movie.primaryKind, DcfFileKind.movie);
    final movieAsset = cardAsset(
      movie.files[DcfFileKind.movie]!,
      DcfFileKind.movie,
    );
    expect(
      movieAsset.metadata,
      isA<MediaFound<ShotMetadata?>>().having((m) => m.value, 'value', isNull),
    );
    final view = movieAsset.part(MediaPart.view).valueOrNull!;
    final decoded = decodeBaselineJpeg(view.read(0, view.length));
    expect((decoded.width, decoded.height), (64, 36));
    for (var i = 0; i < 3; i++) {
      final kind = object(i).primaryKind;
      final shot = cardAsset(
        object(i).files[kind]!,
        kind,
      ).metadata.valueOrNull!;
      expect(
        (shot.year, shot.month, shot.day, shot.hour, shot.minute),
        (2020, 1, 2, 12, i),
        reason: '$i',
      );
      // A DNG reports its own raster, which fullSizeDivisor 64 shrinks; a
      // JPEG's EXIF keeps the shot size.
      expect(
        (shot.width, shot.height),
        i == 1 ? (4928 ~/ 64, 3264 ~/ 64) : (4928, 3264),
        reason: '$i',
      );
      expect(
        (
          orientation: shot.exifOrientation,
          fNumber: shot.fNumberTenths,
          iso: shot.iso,
        ),
        stills[i],
        reason: '$i',
      );
    }
  });

  test('capture bytes preserve exposure, orientation, date and position', () {
    final job = CaptureJob(
      fileId: 100 << 16 | 42,
      dirSuffix: 'RICOH',
      prefix: 'R001',
      kinds: const [DcfFileKind.jpeg, DcfFileKind.dng],
      time: DateTime(2020, 2, 3, 4, 5, 6),
      orientation: 6,
      width: 4928,
      height: 3264,
      av: 192,
      tv: 384,
      sv: 336,
      expComp: 48,
      latitude: 12.25,
      longitude: -34.5,
    );
    const recorder = GeneratedCaptureRecorder(options: _small);
    final metadata = recorder.metadata(job);
    for (final kind in job.kinds) {
      final asset = cardAsset(recorder.file(job, kind, metadata), kind);
      expect(asset.fallback, isNull);
      final shot = asset.metadata.valueOrNull!;
      expect(shot.fNumberTenths, 40);
      expect(shot.iso, 400);
      expect(shot.tv, metadata.exposureT);
      expect(shot.biasTenths, 10);
      expect(shot.exifOrientation, 6);
      expect(shot.year, 2020);
      expect(shot.second, 6);
      expect(shot.latitude, closeTo(12.25, 0.00001));
      // The EXIF keeps west 34°30′; /info negates degrees only.
      expect(shot.longitudeWord, 0x80000000 | 34 << 23 | 30 << 17);
      expect(shot.longitude, closeTo(-33.5, 0.00001));
      final view = asset.part(MediaPart.view).valueOrNull!;
      expect(view.read(0, 2), [0xff, 0xd8]);
      expect(view.read(view.length - 2, 2), [0xff, 0xd9]);
    }
  });

  test('directory pairs merge and media reads stay read-only', () {
    final temporary = Directory.systemTemp.createTempSync('gr2-card-');
    addTearDown(() => temporary.deleteSync(recursive: true));
    final folder = Directory('${temporary.path}/DCIM/100ricoh')
      ..createSync(recursive: true);
    final fields = ExifFields(
      width: 64,
      height: 48,
      dateTime: DateTime(2020, 2, 3),
      orientation: 8,
    );
    final jpeg = generateJpegFile(
      fileName: 'R0010042.JPG',
      fields: fields,
      options: const MediaOptions(viewLongEdge: 64),
    );
    File('${folder.path}/r0010042.jpg').writeAsBytesSync(jpeg);
    File('${folder.path}/r0010042.dng').writeAsBytesSync(
      generateDngFile(
        fileName: 'R0010042.DNG',
        fields: fields,
        options: const MediaOptions(dngPreviewLongEdge: 64),
      ),
    );
    final lines = <String>[];
    final medium = StorageMedium(capacityBytes: 1024 * 1024);
    populateDirectoryCard(medium, '${temporary.path}/DCIM', report: lines.add);
    expect(lines, isEmpty);
    expect(medium.database.count, 1);
    final object = medium.database.objects.single;
    expect(object.imgs, 5);
    final jpegAsset = cardAsset(
      object.files[DcfFileKind.jpeg]!,
      DcfFileKind.jpeg,
    );
    expect(jpegAsset.metadata.valueOrNull!.exifOrientation, 8);
    expect(jpegAsset.metadata.valueOrNull!.width, 64);
    expect(medium.database.latestFileId, 100 << 16 | 42);
    expect(object.files[DcfFileKind.jpeg]!.read(0, jpeg.length), jpeg);
    for (final kind in [DcfFileKind.jpeg, DcfFileKind.dng]) {
      final asset = cardAsset(object.files[kind]!, kind);
      expect(asset.fallback, isNull);
      final view = asset.part(MediaPart.view).valueOrNull!;
      expect(view.read(0, 2), [0xff, 0xd8]);
      expect(view.read(view.length - 2, 2), [0xff, 0xd9]);
    }
    expect(
      jpegAsset.part(MediaPart.full).valueOrNull!.read(0, jpeg.length),
      jpeg,
    );
    expect(File('${folder.path}/r0010042.jpg').readAsBytesSync(), jpeg);
    expect(folder.listSync().length, 2);
  });

  test('an empty top folder or a file of another kind sets latest', () {
    // research/protocol/gr2-http-api.md §6.2: the mount scan FUN_a02a32ca
    // takes file 0 of the highest folder, empty or not, and every DCF-named
    // file of any extension; then latest names no row and the next
    // picture follows that number.
    final jpeg = generateJpegFile(
      fileName: 'R0010001.JPG',
      fields: ExifFields(width: 32, height: 24, dateTime: DateTime(2020, 2, 3)),
      options: _small,
    );
    StorageMedium import(void Function(String root) build) {
      final temporary = Directory.systemTemp.createTempSync('gr2-card-');
      addTearDown(() => temporary.deleteSync(recursive: true));
      Directory('${temporary.path}/100RICOH').createSync();
      File('${temporary.path}/100RICOH/R0010001.JPG').writeAsBytesSync(jpeg);
      build(temporary.path);
      final medium = StorageMedium(capacityBytes: 1024 * 1024);
      populateDirectoryCard(medium, temporary.path, report: (_) {});
      return medium;
    }

    final empty = import((root) => Directory('$root/101RICOH').createSync());
    expect(empty.database.count, 1);
    expect(empty.database.latestFileId, 101 << 16);
    expect(empty.database.latest, isNull);
    expect(empty.database.allocate(), 101 << 16 | 1);
    expect(empty.usedBytes, jpeg.length);

    final other = import((root) {
      File('$root/100RICOH/R0010002.WAV').writeAsBytesSync([1, 2, 3]);
      File('$root/100RICOH/notes.txt').writeAsBytesSync([1, 2, 3, 4]);
    });
    expect(other.database.count, 1);
    expect(other.database.latestFileId, 100 << 16 | 2);
    expect(other.database.latest, isNull);
    expect(other.database.allocate(), 100 << 16 | 3);
    expect(other.usedBytes, jpeg.length + 3);
  });

  test('a card with only an empty folder numbers from that folder', () {
    // The scan leaves file 0 of the empty folder (research/protocol/
    // gr2-http-api.md §6.2); a foreign suffix moves new pictures to the
    // next folder (research/protocol/gr2-emulator.md §2) \[design\].
    for (final (folder, next) in [
      ('100RICOH', 100 << 16 | 1),
      ('100ABCDE', 101 << 16 | 1),
    ]) {
      final temporary = Directory.systemTemp.createTempSync('gr2-card-');
      addTearDown(() => temporary.deleteSync(recursive: true));
      Directory('${temporary.path}/$folder').createSync();
      final medium = StorageMedium(capacityBytes: 1024 * 1024);
      populateDirectoryCard(medium, temporary.path, report: (_) {});
      expect(medium.database.latestFileId, 100 << 16, reason: folder);
      expect(medium.database.allocate(), next, reason: folder);
    }
  });

  test('names with non-ASCII letters are not DCF names', () {
    // The firmware's name matcher FUN_a02a4c12 takes ASCII letters, digits
    // and `_` only (research/protocol/gr2-emulator.md §2); `ı` and `ſ` must
    // not upper-case to `I` and `S`.
    final temporary = Directory.systemTemp.createTempSync('gr2-card-');
    addTearDown(() => temporary.deleteSync(recursive: true));
    final folder = Directory('${temporary.path}/100RICOH')..createSync();
    File('${folder.path}/Rıco0001.jpg').writeAsBytesSync([0]);
    File('${folder.path}/ſ0010002.wav').writeAsBytesSync([0]);
    Directory('${temporary.path}/101rıcoh').createSync();
    final medium = StorageMedium(capacityBytes: 1024 * 1024);
    populateDirectoryCard(medium, temporary.path, report: (_) {});
    expect(medium.database.count, 0);
    expect(medium.database.latestFileId, 100 << 16);
    expect(medium.usedBytes, 0);
  });

  test('a file made by the camera serves its own parts', () {
    final temporary = Directory.systemTemp.createTempSync('gr2-card-');
    addTearDown(() => temporary.deleteSync(recursive: true));
    final folder = Directory('${temporary.path}/100RICOH')..createSync();
    final jpeg = generateJpegFile(
      fileName: 'R0010001.JPG',
      fields: ExifFields(width: 64, height: 48, dateTime: DateTime(2020)),
      options: _small,
    );
    File('${folder.path}/R0010001.JPG').writeAsBytesSync(jpeg);
    final lines = <String>[];
    final medium = StorageMedium(capacityBytes: 1024 * 1024);
    populateDirectoryCard(medium, temporary.path, report: lines.add);
    expect(lines, isEmpty);
    final file = medium.database.objects.single.files[DcfFileKind.jpeg]!;
    final asset = cardAsset(file, DcfFileKind.jpeg);
    final source = MemoryByteSource(jpeg);
    for (final (part, span) in [
      (MediaPart.thumb, locateThumbnail(source).valueOrNull!),
      (MediaPart.view, locateView(source).valueOrNull!),
    ]) {
      final served = asset.part(part).valueOrNull!;
      expect(served.length, span.length);
      expect(served.read(0, span.length), jpeg.sublist(span.offset, span.end));
    }
    expect(asset.metadata.valueOrNull!.year, 2020);
    expect(asset.part(MediaPart.full).valueOrNull!.length, jpeg.length);
  });

  test('files that lack what the firmware extracts get fallbacks', () {
    final temporary = Directory.systemTemp.createTempSync('gr2-card-');
    addTearDown(() => temporary.deleteSync(recursive: true));
    final folder = Directory('${temporary.path}/100RICOH')..createSync();
    final modified = DateTime(2021, 3, 4, 5, 6, 7);
    final plain = encodeJpeg(
      drawTestCard(width: 32, height: 24, lines: const ['X']),
    );
    final dng = buildDng(
      fields: ExifFields(width: 6, height: 4, dateTime: DateTime(2022, 5, 6)),
      rawSamples: Uint8List(24),
      preview: Uint8List(0),
      previewWidth: 2,
      previewHeight: 2,
      thumbnail: Raster(2, 2),
    );
    for (final (name, bytes) in [
      ('R0010001.JPG', plain),
      ('R0010002.DNG', dng),
      ('R0010003.MOV', movieClip),
    ]) {
      File('${folder.path}/$name')
        ..writeAsBytesSync(bytes)
        ..setLastModifiedSync(modified);
    }
    final lines = <String>[];
    final medium = StorageMedium(capacityBytes: 1024 * 1024);
    populateDirectoryCard(
      medium,
      temporary.path,
      options: _small,
      cache: GeneratedBytesCache(budgetBytes: 0),
      report: lines.add,
    );
    const jpegLine =
        '100RICOH/R0010001.JPG: no shot metadata, no EXIF thumbnail, no view '
        'image; serving fallbacks';
    expect(lines, [
      jpegLine,
      '100RICOH/R0010002.DNG: no DNG preview; serving fallbacks',
      '100RICOH/R0010003.MOV: no RTHU view; serving fallbacks',
    ]);
    final objects = medium.database.objects;
    expect(objects, hasLength(3));

    final jpeg = _asset(objects[0], DcfFileKind.jpeg);
    for (final part in MediaPart.values) {
      final served = jpeg.part(part).valueOrNull!;
      expect(served.read(0, served.length), plain, reason: '$part');
    }
    final shot = jpeg.metadata.valueOrNull!;
    expect(
      (shot.year, shot.month, shot.day, shot.hour, shot.minute, shot.second),
      (2021, 3, 4, 5, 6, 7),
    );
    expect(shot.exposureKnown, isFalse);
    expect(
      (shot.tv, shot.fNumberTenths, shot.iso, shot.biasTenths),
      (0, 0, 0, 0),
    );
    expect((shot.width, shot.height), (0, 0));
    expect((shot.model, shot.hasPosition, shot.aspectRatio), ('', false, ''));
    expect(shot.exifOrientation, 1);

    final raw = _asset(objects[1], DcfFileKind.dng);
    expect(raw.metadata.valueOrNull!.year, 2022);
    expect(raw.part(MediaPart.full).valueOrNull!.length, dng.length);
    expect(
      raw.part(MediaPart.thumb).failureOrNull,
      MediaFailure.unsupportedPart,
    );
    final preview = raw.part(MediaPart.view).valueOrNull!;
    final decoded = decodeBaselineJpeg(preview.read(0, preview.length));
    expect((decoded.width, decoded.height), (64, 42));

    final movie = _asset(objects[2], DcfFileKind.movie);
    expect(movie.metadata.valueOrNull, isNull);
    final still = movie.part(MediaPart.view).valueOrNull!;
    final frame = decodeBaselineJpeg(still.read(0, still.length));
    expect((frame.width, frame.height), (64, 36));
    expect(still.read(0, still.length), still.read(0, still.length));
    final full = movie.part(MediaPart.full).valueOrNull!;
    expect(full.read(0, full.length), movieClip);
  });

  test('metadata without a capture date takes the modification time', () {
    final temporary = Directory.systemTemp.createTempSync('gr2-card-');
    addTearDown(() => temporary.deleteSync(recursive: true));
    final folder = Directory('${temporary.path}/100RICOH')..createSync();
    final modified = DateTime(2021, 3, 4, 5, 6, 7);
    final bytes = generateJpegFile(
      fileName: 'R0010005.JPG',
      fields: ExifFields(
        width: 64,
        height: 48,
        dateTime: DateTime(2020, 1, 2, 3, 4, 5),
        iso: 400,
      ),
      options: _small,
    );
    final date = '2020:01:02 03:04:05'.codeUnits;
    var replaced = 0;
    for (var at = 0; at + date.length <= bytes.length; at++) {
      var same = true;
      for (var i = 0; i < date.length && same; i++) {
        same = bytes[at + i] == date[i];
      }
      if (same) {
        bytes.setAll(at, '0000:00:00 00:00:00'.codeUnits);
        replaced++;
      }
    }
    expect(replaced, greaterThan(0));
    File('${folder.path}/R0010005.JPG')
      ..writeAsBytesSync(bytes)
      ..setLastModifiedSync(modified);
    final lines = <String>[];
    final medium = StorageMedium(capacityBytes: 1024 * 1024);
    populateDirectoryCard(medium, temporary.path, report: lines.add);
    expect(lines, [
      '100RICOH/R0010005.JPG: no capture date; serving fallbacks',
    ]);
    final object = medium.database.objects.single;
    final shot = _asset(object, DcfFileKind.jpeg).metadata.valueOrNull!;
    expect((shot.year, shot.month, shot.day), (2021, 3, 4));
    expect((shot.iso, shot.width, shot.exposureKnown), (400, 64, true));
  });

  test('directory reads are clamped and storage errors are typed', () {
    final temporary = Directory.systemTemp.createTempSync('gr2-card-');
    addTearDown(() => temporary.deleteSync(recursive: true));
    final folder = Directory('${temporary.path}/100RICOH')..createSync();
    final file = File('${folder.path}/R0010001.JPG')
      ..writeAsBytesSync(List.filled(10, 7));
    final medium = StorageMedium(capacityBytes: 1024 * 1024);
    populateDirectoryCard(medium, temporary.path, report: (_) {});
    final source = mediaSource(
      medium.database.objects.single.files[DcfFileKind.jpeg]!,
    );
    expect(source.read(4, 1 << 40), List.filled(6, 7));
    expect(source.read(10, 4), isEmpty);
    // Bytes appended after the listing are not served.
    file.writeAsBytesSync(List.filled(20, 7));
    expect(source.read(0, 100), hasLength(10));
    file.deleteSync();
    expect(() => source.read(0, 4), throwsA(isA<ByteSourceException>()));
  });

  test('import refuses links, duplicate directories and conflicts', () async {
    final temporary = Directory.systemTemp.createTempSync('gr2-card-');
    addTearDown(() => temporary.deleteSync(recursive: true));
    final root = Directory('${temporary.path}/DCIM')..createSync();
    final outside = Directory('${temporary.path}/outside')..createSync();
    File('${outside.path}/secret.jpg').writeAsStringSync('secret');
    final medium = StorageMedium(capacityBytes: 1024);
    void refused() => expect(
      () => populateDirectoryCard(medium, root.path, report: (_) {}),
      throwsFormatException,
    );

    final link = Link('${root.path}/100RICOH')..createSync(outside.path);
    refused();
    link.deleteSync();
    final folder = Directory(link.path)..createSync();
    final file = Link('${folder.path}/R0010001.JPG')
      ..createSync('${outside.path}/secret.jpg');
    refused();
    file.deleteSync();

    // A Unix domain socket node is a non-regular entry made without
    // external tools.
    final node = '${folder.path}/R0010002.JPG';
    final server = await RawServerSocket.bind(
      InternetAddress(node, type: InternetAddressType.unix),
      0,
    );
    addTearDown(server.close);
    expect(
      FileSystemEntity.typeSync(node),
      FileSystemEntityType.unixDomainSock,
    );
    refused();
    await server.close();
    if (FileSystemEntity.typeSync(node) != FileSystemEntityType.notFound) {
      File(node).deleteSync();
    }

    // A directory with a DCF file name is refused, not skipped, and the
    // importable file before it is not installed.
    final first = File('${folder.path}/R0010001.JPG')
      ..writeAsStringSync('not jpeg');
    for (final name in ['R0010002.JPG', 'R0010002.DNG', 'R0010002.MOV']) {
      final shaped = Directory('${folder.path}/$name')..createSync();
      refused();
      expect(medium.database.count, 0, reason: name);
      shaped.deleteSync();
    }
    first.deleteSync();

    final other = Directory('${root.path}/100ABCDE')..createSync();
    refused();
    other.deleteSync();

    File('${folder.path}/R0010001.JPG').writeAsStringSync('not jpeg');
    File('${folder.path}/ABCD0001.JPG').writeAsStringSync('not jpeg');
    refused();
    expect(medium.database.count, 0);
    File('${folder.path}/ABCD0001.JPG').deleteSync();
    File('${folder.path}/R0010001.JPG').deleteSync();

    // Each case pairs a control that imports with the refused tree.
    void conflicts(List<String> names, {required List<String> control}) {
      final files = [for (final n in names) File('${folder.path}/$n')];
      for (final f in files) {
        if (control.contains(f.uri.pathSegments.last)) {
          f.writeAsStringSync('not jpeg');
        }
      }
      final controlMedium = StorageMedium(capacityBytes: 1024);
      populateDirectoryCard(controlMedium, root.path, report: (_) {});
      expect(controlMedium.database.count, 1, reason: '$control imports');
      for (final f in files) {
        f.writeAsStringSync('not jpeg');
      }
      refused();
      expect(medium.database.count, 0, reason: '$names');
      for (final f in files) {
        f.deleteSync();
      }
    }

    // A file number of 0 is not a DCF number.
    conflicts(['R0010000.JPG', 'R0010001.JPG'], control: ['R0010001.JPG']);
    // Paths are sorted, so the JPEG loads first and the movie is refused.
    conflicts(['R0010001.JPG', 'R0010001.MOV'], control: ['R0010001.JPG']);
    // A lower-case extension sorts after MOV: the movie loads first and
    // the picture is refused.
    conflicts(['R0010001.MOV', 'R0010001.jpg'], control: ['R0010001.MOV']);
    // Two names of one kind that differ only in case can exist only on a
    // case-sensitive file system.
    final upper = File('${folder.path}/R0010001.JPG')
      ..writeAsStringSync('not jpeg');
    final lower = File('${folder.path}/R0010001.jpg');
    final caseSensitive = !lower.existsSync();
    upper.deleteSync();
    if (caseSensitive) {
      conflicts(['R0010001.JPG', 'R0010001.jpg'], control: ['R0010001.JPG']);
    }
  });

  // research/protocol/gr2-emulator.md §2 [design]: a picture taken with
  // sensitivity auto or auto_hi (the default is auto) records ISO 100,
  // which `/info` prints as `sv`.
  test('auto sensitivity records ISO 100', () {
    const recorder = GeneratedCaptureRecorder(options: _small);
    int iso(int sv) => recorder
        .metadata(
          CaptureJob(
            fileId: 100 << 16 | 1,
            dirSuffix: 'RICOH',
            prefix: 'R001',
            kinds: const [DcfFileKind.jpeg],
            time: DateTime.utc(2020, 1, 2, 12),
            orientation: 1,
            width: 4928,
            height: 3264,
            av: 144,
            tv: 384,
            sv: sv,
            expComp: 0,
          ),
        )
        .iso;
    expect(iso(ExposureValue.svAuto), 100);
    expect(iso(ExposureValue.svAutoHi), 100);
    expect(iso(288), 200);
  });

  // research/protocol/gr2-emulator.md §2: `--pictures` alternates two
  // folders and moves to the next pair every 19,998 pictures, so file
  // numbers stay within 0001-9999.
  test('generated pictures roll over to the next folder pair', () {
    final medium = StorageMedium(capacityBytes: 0);
    populateGeneratedCard(medium, count: 19999, options: _small);
    final database = medium.database;
    expect(database.byFileId(100 << 16 | 9999), isNotNull);
    expect(database.byFileId(101 << 16 | 9999), isNotNull);
    final rolled = database.byFileId(102 << 16 | 1)!;
    expect(
      (rolled.dirName, rolled.fileName(rolled.primaryKind)),
      ('102RICOH', 'R0010001.JPG'),
    );
  });
}

MediaAsset _asset(DcfObject object, DcfFileKind kind) =>
    cardAsset(object.files[kind]!, kind);
