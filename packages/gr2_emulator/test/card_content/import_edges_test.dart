import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:gr2_emulator/src/camera/capture.dart';
import 'package:gr2_emulator/src/camera/card.dart' hide MemoryByteSource;
import 'package:gr2_emulator/src/card_content/card_content.dart';
import 'package:gr2_emulator/src/media/media.dart';
import 'package:test/test.dart';

import '../media/support/baseline_decoder.dart';
import '../media/support/jpeg_fixture.dart' as fixture;

const _small = MediaOptions(
  fullSizeDivisor: 64,
  viewLongEdge: 64,
  dngPreviewLongEdge: 64,
  movieViewLongEdge: 64,
  thumbnailWidth: 32,
  thumbnailHeight: 24,
);

final _fields = ExifFields(
  width: 96,
  height: 64,
  dateTime: DateTime(2020, 1, 2, 3, 4, 5),
);

/// Replaces every copy of [from] in [bytes] with [to], same length.
void _replace(Uint8List bytes, String from, String to) {
  final pattern = latin1.encode(from);
  var changed = 0;
  for (var at = 0; at + pattern.length <= bytes.length; at++) {
    var same = true;
    for (var i = 0; i < pattern.length && same; i++) {
      same = bytes[at + i] == pattern[i];
    }
    if (same) {
      bytes.setAll(at, latin1.encode(to));
      changed++;
    }
  }
  expect(changed, greaterThan(0));
}

void main() {
  group('measured exposure', () {
    CaptureJob job(Duration exposure) => CaptureJob(
      fileId: 100 << 16 | 1,
      dirSuffix: 'RICOH',
      prefix: 'R001',
      kinds: const [DcfFileKind.jpeg, DcfFileKind.dng],
      time: DateTime(2020, 1, 2),
      orientation: 1,
      width: 4928,
      height: 3264,
      av: 192,
      tv: 384,
      sv: 336,
      expComp: 0,
      exposure: exposure,
    );

    for (final (exposure, tv) in [
      (const Duration(milliseconds: 4), 2500),
      (const Duration(microseconds: 1), 65535),
      (const Duration(microseconds: 152), 65535),
      (const Duration(microseconds: 153), 65359),
      (const Duration(microseconds: 1000001), 10),
      (const Duration(milliseconds: 1050), 10),
      (const Duration(microseconds: 1099999), 10),
      (const Duration(milliseconds: 1100), -11),
      (const Duration(seconds: 1), 10),
      (const Duration(seconds: 214, milliseconds: 700), -2147),
      (const Duration(seconds: 214, milliseconds: 800), -2148),
      (const Duration(seconds: 300), -3000),
      (const Duration(hours: 3), -108000),
      (const Duration(seconds: 6553, milliseconds: 700), -65530),
      (const Duration(seconds: 65535), -655350),
      (const Duration(seconds: 65536), -655350),
      (const Duration(days: 1), -655350),
      (const Duration(microseconds: 0x7fffffffffffffff), -655350),
    ]) {
      test('$exposure is stored as $tv in both files', () {
        const recorder = GeneratedCaptureRecorder(options: _small);
        final capture = job(exposure);
        final metadata = recorder.metadata(capture);
        for (final kind in capture.kinds) {
          final file = recorder.file(capture, kind, metadata);
          final shot = cardAsset(file, kind).metadata.valueOrNull!;
          expect(shot.tv, tv, reason: '$kind');
        }
      });
    }
  });

  test('capture dates decide the import fallback by the calendar', () {
    final temporary = Directory.systemTemp.createTempSync('gr2-card-');
    addTearDown(() => temporary.deleteSync(recursive: true));
    final folder = Directory('${temporary.path}/100RICOH')..createSync();
    final modified = DateTime(2021, 3, 4, 5, 6, 7);
    for (final (number, date) in [
      (1, '2020:02:31 03:04:05'),
      (2, '2020:01:02 99:99:99'),
      (3, '2020:02:29 23:59:59'),
    ]) {
      final name = 'R001000$number.JPG';
      final bytes = generateJpegFile(
        fileName: name,
        fields: _fields,
        options: _small,
      );
      _replace(bytes, '2020:01:02 03:04:05', date);
      File('${folder.path}/$name')
        ..writeAsBytesSync(bytes)
        ..setLastModifiedSync(modified);
    }
    final lines = <String>[];
    final medium = StorageMedium(capacityBytes: 1024 * 1024);
    populateDirectoryCard(medium, temporary.path, report: lines.add);
    expect(lines, [
      '100RICOH/R0010001.JPG: no capture date; serving fallbacks',
      '100RICOH/R0010002.JPG: no capture date; serving fallbacks',
    ]);
    final objects = medium.database.objects;
    for (final (index, time) in [
      (0, modified),
      (1, modified),
      (2, DateTime(2020, 2, 29, 23, 59, 59)),
    ]) {
      final object = objects[index];
      final shot = cardAsset(
        object.files[DcfFileKind.jpeg]!,
        DcfFileKind.jpeg,
      ).metadata.valueOrNull!;
      expect(
        DateTime(
          shot.year,
          shot.month,
          shot.day,
          shot.hour,
          shot.minute,
          shot.second,
        ),
        time,
        reason: '$index',
      );
      expect(
        (shot.year, shot.month, shot.day, shot.hour, shot.minute),
        (time.year, time.month, time.day, time.hour, time.minute),
      );
      expect(shot.exposureKnown, isTrue);
    }
  });

  test('a DNG preview without an offset gets the placeholder', () {
    final temporary = Directory.systemTemp.createTempSync('gr2-card-');
    addTearDown(() => temporary.deleteSync(recursive: true));
    final folder = Directory('${temporary.path}/100RICOH')..createSync();
    final dng = generateDngFile(
      fileName: 'R0010001.DNG',
      fields: _fields,
      options: _small,
    );
    final header = DngHeader.parse(MemoryByteSource(dng)).valueOrNull!;
    final entry = header.walk.valueOffset(DngIfd.preview, Tag.stripOffsets);
    // Rename the preview's StripOffsets entry; its count stays nonzero.
    ByteData.sublistView(dng).setUint16(entry - 8, 0xdead);
    File('${folder.path}/R0010001.DNG').writeAsBytesSync(dng);
    final lines = <String>[];
    final medium = StorageMedium(capacityBytes: 1024 * 1024);
    populateDirectoryCard(
      medium,
      temporary.path,
      options: _small,
      cache: GeneratedBytesCache(budgetBytes: 0),
      report: lines.add,
    );
    expect(lines, ['100RICOH/R0010001.DNG: no DNG preview; serving fallbacks']);
    final asset = cardAsset(
      medium.database.objects.single.files[DcfFileKind.dng]!,
      DcfFileKind.dng,
    );
    final view = asset.part(MediaPart.view).valueOrNull!;
    final decoded = decodeBaselineJpeg(view.read(0, view.length));
    expect(decoded.width, 64);
    final full = asset.part(MediaPart.full).valueOrNull!;
    expect(full.read(0, full.length), dng);
  });

  test('a JPEG thumbnail without an offset falls back to the file', () {
    final temporary = Directory.systemTemp.createTempSync('gr2-card-');
    addTearDown(() => temporary.deleteSync(recursive: true));
    final folder = Directory('${temporary.path}/100RICOH')..createSync();
    final jpeg = generateJpegFile(
      fileName: 'R0010001.JPG',
      fields: _fields,
      options: _small,
    );
    final walk = CameraJpegHeader.parse(MemoryByteSource(jpeg))
        .valueOrNull!
        .walk;
    final entry =
        walk.tiffBase +
        walk.valueOffset(JpegIfd.thumbnail, Tag.thumbnailOffset);
    // Rename IFD1's JPEGInterchangeFormat entry; its length tag stays.
    ByteData.sublistView(jpeg).setUint16(entry - 8, 0xdead);
    File('${folder.path}/R0010001.JPG').writeAsBytesSync(jpeg);
    final lines = <String>[];
    final medium = StorageMedium(capacityBytes: 1024 * 1024);
    populateDirectoryCard(medium, temporary.path, report: lines.add);
    expect(lines, [
      '100RICOH/R0010001.JPG: no EXIF thumbnail; serving fallbacks',
    ]);
    final asset = cardAsset(
      medium.database.objects.single.files[DcfFileKind.jpeg]!,
      DcfFileKind.jpeg,
    );
    for (final part in [MediaPart.thumb, MediaPart.full]) {
      final bytes = asset.part(part).valueOrNull!;
      expect(bytes.read(0, bytes.length), jpeg, reason: '$part');
    }
    expect(asset.metadata.valueOrNull!.width, 96);
  });

  group('an unreadable DNG preview gets the placeholder', () {
    Uint8List dng() => generateDngFile(
      fileName: 'R0010001.DNG',
      fields: _fields,
      options: _small,
    );
    ByteSpan preview(Uint8List bytes) =>
        locateDngPreview(MemoryByteSource(bytes)).valueOrNull!;

    void expectPlaceholder(Uint8List bytes) {
      final temporary = Directory.systemTemp.createTempSync('gr2-card-');
      addTearDown(() => temporary.deleteSync(recursive: true));
      final folder = Directory('${temporary.path}/100RICOH')..createSync();
      File('${folder.path}/R0010001.DNG').writeAsBytesSync(bytes);
      final lines = <String>[];
      final medium = StorageMedium(capacityBytes: 1024 * 1024);
      populateDirectoryCard(
        medium,
        temporary.path,
        options: _small,
        cache: GeneratedBytesCache(budgetBytes: 0),
        report: lines.add,
      );
      expect(lines, [
        '100RICOH/R0010001.DNG: no DNG preview; serving fallbacks',
      ]);
      final asset = cardAsset(
        medium.database.objects.single.files[DcfFileKind.dng]!,
        DcfFileKind.dng,
      );
      final view = asset.part(MediaPart.view).valueOrNull!;
      expect(decodeBaselineJpeg(view.read(0, view.length)).width, 64);
      final full = asset.part(MediaPart.full).valueOrNull!;
      expect(full.read(0, full.length), bytes);
      final shot = asset.metadata.valueOrNull!;
      expect(
        (shot.year, shot.month, shot.day, shot.hour, shot.minute, shot.second),
        (2020, 1, 2, 3, 4, 5),
      );
    }

    void setCount(Uint8List bytes, int count) {
      final header = DngHeader.parse(MemoryByteSource(bytes)).valueOrNull!;
      final value = header.walk.valueOffset(
        DngIfd.preview,
        Tag.stripByteCounts,
      );
      ByteData.sublistView(bytes).setUint32(value, count);
    }

    /// Replaces the preview strip with [jpeg], which must be shorter.
    Uint8List withPreview(Uint8List jpeg) {
      final bytes = dng();
      final span = preview(bytes);
      expect(jpeg.length, lessThan(span.length));
      bytes.setAll(span.offset, jpeg);
      setCount(bytes, jpeg.length);
      return bytes;
    }

    test('a valid preview is served as it is', () {
      final bytes = dng();
      final span = preview(bytes);
      expect(
        isDecodableJpeg(
          Uint8List.sublistView(bytes, span.offset, span.offset + span.length),
        ),
        isTrue,
      );
      final temporary = Directory.systemTemp.createTempSync('gr2-card-');
      addTearDown(() => temporary.deleteSync(recursive: true));
      final folder = Directory('${temporary.path}/100RICOH')..createSync();
      File('${folder.path}/R0010001.DNG').writeAsBytesSync(bytes);
      final lines = <String>[];
      final medium = StorageMedium(capacityBytes: 1024 * 1024);
      populateDirectoryCard(medium, temporary.path, report: lines.add);
      expect(lines, isEmpty);
    });

    test('a preview with fill bytes before a restart marker', () {
      final jpeg = fixture.restartJpeg([0xff, 0xff, 0xd0]);
      final bytes = withPreview(jpeg);
      final temporary = Directory.systemTemp.createTempSync('gr2-card-');
      addTearDown(() => temporary.deleteSync(recursive: true));
      final folder = Directory('${temporary.path}/100RICOH')..createSync();
      File('${folder.path}/R0010001.DNG').writeAsBytesSync(bytes);
      final lines = <String>[];
      final medium = StorageMedium(capacityBytes: 1024 * 1024);
      populateDirectoryCard(medium, temporary.path, report: lines.add);
      expect(lines, isEmpty);
      final asset = cardAsset(
        medium.database.objects.single.files[DcfFileKind.dng]!,
        DcfFileKind.dng,
      );
      final view = asset.part(MediaPart.view).valueOrNull!;
      expect(view.read(0, view.length), jpeg);
      final full = asset.part(MediaPart.full).valueOrNull!;
      expect(full.read(0, full.length), bytes);
    });

    test('an extended preview with a 16-bit table is served as it is', () {
      final jpeg = fixture.jpeg([
        fixture.soi,
        fixture.dqt(precision: 1),
        fixture.sof(marker: 0xc1),
        fixture.tables(),
        fixture.sos(),
        fixture.entropy('00'),
        fixture.eoi,
      ]);
      final bytes = withPreview(jpeg);
      final temporary = Directory.systemTemp.createTempSync('gr2-card-');
      addTearDown(() => temporary.deleteSync(recursive: true));
      final folder = Directory('${temporary.path}/100RICOH')..createSync();
      File('${folder.path}/R0010001.DNG').writeAsBytesSync(bytes);
      final lines = <String>[];
      final medium = StorageMedium(capacityBytes: 1024 * 1024);
      populateDirectoryCard(medium, temporary.path, report: lines.add);
      expect(lines, isEmpty);
      final asset = cardAsset(
        medium.database.objects.single.files[DcfFileKind.dng]!,
        DcfFileKind.dng,
      );
      final view = asset.part(MediaPart.view).valueOrNull!;
      expect(view.read(0, view.length), jpeg);
    });

    test('a preview of height zero with DNL', () {
      final jpeg = fixture.jpeg([
        fixture.soi,
        fixture.dqt(),
        fixture.sof(height: 0),
        fixture.tables(),
        fixture.sos(),
        fixture.entropy('00'),
        fixture.segment(0xdc, [0, 8]),
        fixture.eoi,
      ]);
      expectPlaceholder(withPreview(jpeg));
    });

    test('a preview with stray bytes between segments is served', () {
      final jpeg = fixture.jpeg([
        fixture.soi,
        [0x12, 0x34],
        fixture.dqt(),
        fixture.sof(),
        fixture.tables(),
        fixture.sos(),
        fixture.entropy('00'),
        fixture.eoi,
      ]);
      final bytes = withPreview(jpeg);
      final temporary = Directory.systemTemp.createTempSync('gr2-card-');
      addTearDown(() => temporary.deleteSync(recursive: true));
      final folder = Directory('${temporary.path}/100RICOH')..createSync();
      File('${folder.path}/R0010001.DNG').writeAsBytesSync(bytes);
      final lines = <String>[];
      final medium = StorageMedium(capacityBytes: 1024 * 1024);
      populateDirectoryCard(medium, temporary.path, report: lines.add);
      expect(lines, isEmpty);
      final asset = cardAsset(
        medium.database.objects.single.files[DcfFileKind.dng]!,
        DcfFileKind.dng,
      );
      final view = asset.part(MediaPart.view).valueOrNull!;
      expect(view.read(0, view.length), jpeg);
    });

    test('a preview with a reserved marker segment', () {
      final jpeg = fixture.jpeg([
        fixture.soi,
        fixture.segment(0x02, []),
        fixture.dqt(),
        fixture.sof(),
        fixture.tables(),
        fixture.sos(),
        fixture.entropy('00'),
        fixture.eoi,
      ]);
      expectPlaceholder(withPreview(jpeg));
    });

    test('a preview of height zero without DNL', () {
      final jpeg = fixture.jpeg([
        fixture.soi,
        fixture.dqt(),
        fixture.sof(height: 0),
        fixture.tables(),
        fixture.sos(),
        fixture.eoi,
      ]);
      expectPlaceholder(withPreview(jpeg));
    });

    test('an 8-bit preview that decodes a DC size of 12', () {
      final jpeg = fixture.jpeg([
        fixture.soi,
        fixture.dqt(),
        fixture.sof(),
        fixture.dht(0, 0, [1, 1], [0, 12]),
        fixture.dht(1, 0, [1], [0x00]),
        fixture.sos(),
        fixture.entropy('10${'1' * 12}0'),
        fixture.eoi,
      ]);
      expectPlaceholder(withPreview(jpeg));
    });

    test('a preview with fill bytes before start-of-image', () {
      expectPlaceholder(
        withPreview(
          fixture.jpeg([
            [0xff],
            fixture.grayJpeg(),
          ]),
        ),
      );
    });

    test('a preview with a Huffman code of all ones', () {
      final jpeg = fixture.jpeg([
        fixture.soi,
        fixture.dqt(),
        fixture.sof(),
        fixture.dht(0, 0, [2], [0, 1]),
        fixture.dht(1, 0, [1], [0x00]),
        fixture.sos(),
        fixture.entropy('00'),
        fixture.eoi,
      ]);
      expectPlaceholder(withPreview(jpeg));
    });

    test('a preview with a restart marker of the wrong number', () {
      expectPlaceholder(withPreview(fixture.restartJpeg([0xff, 0xff, 0xd1])));
    });

    test('a preview with fractional sampling factors', () {
      final jpeg = fixture.jpeg([
        fixture.soi,
        fixture.dqt(),
        fixture.sof(components: [(1, 0x31, 0), (2, 0x21, 0), (3, 0x11, 0)]),
        fixture.tables(),
        fixture.sos([(1, 0), (2, 0), (3, 0)]),
        fixture.entropy('00' * 6),
        fixture.eoi,
      ]);
      expectPlaceholder(withPreview(jpeg));
    });

    Uint8List components(int count) => fixture.jpeg([
      fixture.soi,
      fixture.dqt(),
      fixture.sof(
        components: [for (var id = 1; id <= count; id++) (id, 0x11, 0)],
      ),
      fixture.tables(),
      for (var id = 1; id <= count; id++) ...[
        fixture.sos([(id, 0)]),
        fixture.entropy('00'),
      ],
      fixture.eoi,
    ]);

    test('a preview of two components', () {
      // libjpeg-turbo 3.2.1 gives two components no colour space
      // (JCS_UNKNOWN); TurboJPEG, Skia and ImageIO cannot decode them.
      expectPlaceholder(withPreview(components(2)));
    });

    test('a preview of five components', () {
      expectPlaceholder(withPreview(components(5)));
    });

    test('a 12-bit preview', () {
      final jpeg = fixture.jpeg([
        fixture.soi,
        fixture.dqt(),
        fixture.sof(marker: 0xc1, precision: 12),
        fixture.tables(),
        fixture.sos(),
        fixture.entropy('00'),
        fixture.eoi,
      ]);
      expectPlaceholder(withPreview(jpeg));
    });

    test('a preview wider than 65500 pixels', () {
      final jpeg = fixture.jpeg([
        fixture.soi,
        fixture.dqt(),
        fixture.sof(width: 65501, height: 1),
        fixture.tables(),
        fixture.sos(),
        fixture.entropy('00' * 8188),
        fixture.eoi,
      ]);
      expectPlaceholder(withPreview(jpeg));
    });

    test('a two-byte preview', () {
      final bytes = dng();
      setCount(bytes, 2);
      expectPlaceholder(bytes);
    });

    test('a preview cut inside its scan', () {
      final bytes = dng();
      setCount(bytes, preview(bytes).length - 40);
      expectPlaceholder(bytes);
    });

    test('a preview without Huffman tables', () {
      final bytes = dng();
      final span = preview(bytes);
      var renamed = 0;
      for (var at = span.offset; at + 1 < span.offset + span.length; at++) {
        if (bytes[at] == 0xff && bytes[at + 1] == 0xc4) {
          bytes[at + 1] = 0xe5; // DHT becomes an ignored APP5 segment.
          renamed++;
        }
      }
      expect(renamed, greaterThan(0));
      expectPlaceholder(bytes);
    });

    test('a preview whose scan data is corrupt', () {
      final bytes = dng();
      final span = preview(bytes);
      var scan = span.offset;
      while (!(bytes[scan] == 0xff && bytes[scan + 1] == 0xda)) {
        scan++;
      }
      final data = scan + 2 + (bytes[scan + 2] << 8 | bytes[scan + 3]);
      // FF bytes not followed by 00 read as fill before a marker, so the
      // scan data ends before its blocks do.
      bytes.fillRange(data, span.offset + span.length - 2, 0xff);
      expectPlaceholder(bytes);
    });
  });

  test('a DCIM tree is refused past 2^61 bytes, not summed past it', () {
    final temporary = Directory.systemTemp.createTempSync('gr2-card-');
    addTearDown(() => temporary.deleteSync(recursive: true));
    final folder = Directory('${temporary.path}/100RICOH')..createSync();
    for (final number in [1, 2]) {
      File('${folder.path}/R001000$number.JPG').writeAsBytesSync([0]);
    }
    // Listed lengths stand in for files no file system holds.
    DirectoryCard load(int Function(String name) length) => importDirectoryCard(
      temporary.path,
      report: (_) {},
      fileLength: (file) => length(file.uri.pathSegments.last),
    );

    expect(
      load((name) => maxCardContentBytes ~/ 2).usedBytes,
      maxCardContentBytes,
    );
    for (final second in [
      maxCardContentBytes ~/ 2 + 1,
      1 << 62,
      0x7FFFFFFFFFFFFFFF,
    ]) {
      expect(
        () => load(
          (name) => name == 'R0010001.JPG' ? maxCardContentBytes ~/ 2 : second,
        ),
        throwsA(
          isA<FormatException>()
              .having(
                (e) => e.message,
                'message',
                'DCIM tree holds more than 2^61 bytes, the most the emulator '
                    'sizes a card for',
              )
              .having((e) => e.source, 'source', endsWith('R0010002.JPG')),
        ),
        reason: '$second',
      );
    }
  });

  test(
    'files of other kinds count toward 2^61 bytes and skip odd entries',
    () async {
      // research/protocol/gr2-emulator.md §2.
      final temporary = Directory.systemTemp.createTempSync('gr2-card-');
      addTearDown(() => temporary.deleteSync(recursive: true));
      final folder = Directory('${temporary.path}/100RICOH')..createSync();
      File('${folder.path}/R0010001.JPG').writeAsBytesSync([0]);
      File('${folder.path}/R0010002.WAV').writeAsBytesSync([0]);
      expect(
        () => importDirectoryCard(
          temporary.path,
          report: (_) {},
          fileLength: (file) => maxCardContentBytes ~/ 2 + 1,
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.source,
            'source',
            endsWith('R0010002.WAV'),
          ),
        ),
      );
      // Numbered 0, a directory, a link and a socket with such names are
      // skipped.
      File('${folder.path}/R0010002.WAV').deleteSync();
      File('${folder.path}/R0010000.WAV').writeAsBytesSync([0]);
      Directory('${folder.path}/R0010003.WAV').createSync();
      Link('${folder.path}/R0010004.WAV')
          .createSync('${folder.path}/R0010001.JPG');
      final server = await RawServerSocket.bind(
        InternetAddress(
          '${folder.path}/R0010005.WAV',
          type: InternetAddressType.unix,
        ),
        0,
      );
      addTearDown(server.close);
      final medium = StorageMedium(capacityBytes: 1024);
      importDirectoryCard(temporary.path, report: (_) {}).addTo(medium);
      expect(medium.database.latestFileId, 100 << 16 | 1);
      expect(medium.usedBytes, 1);
    },
  );
}
