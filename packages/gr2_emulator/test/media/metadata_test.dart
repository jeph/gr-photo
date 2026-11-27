import 'dart:typed_data';

import 'package:gr2_emulator/src/media/apex.dart';
import 'package:gr2_emulator/src/media/byte_source.dart';
import 'package:gr2_emulator/src/media/dng.dart';
import 'package:gr2_emulator/src/media/exif.dart';
import 'package:gr2_emulator/src/media/header_window.dart';
import 'package:gr2_emulator/src/media/media_asset.dart';
import 'package:gr2_emulator/src/media/media_result.dart';
import 'package:gr2_emulator/src/media/metadata_reader.dart';
import 'package:gr2_emulator/src/media/raster.dart';
import 'package:gr2_emulator/src/media/shot_metadata.dart';
import 'package:test/test.dart';

void main() {
  group('DNG TIFF byte order', () {
    for (final endian in [Endian.big, Endian.little]) {
      test('$endian EXIF metadata and thumbnail offsets', () {
        final source = MemoryByteSource(_jpeg(endian));
        final metadata = readJpegMetadata(source).valueOrNull!;
        expect(metadata.width, 600);
        expect(metadata.height, 400);
        expect(metadata.model, 'GR II');
        expect(metadata.exifOrientation, 6);
        expect(metadata.tv, 2500);
        expect(metadata.year, 2026);
        final span = locateThumbnail(source).valueOrNull!;
        expect(span.offset, 512);
        expect(span.length, 4);
        expect(source.read(span.offset, span.length), [255, 216, 255, 217]);
      });

      test('$endian EXIF rejects a bad relative IFD offset', () {
        final bytes = _jpeg(endian);
        ByteData.sublistView(bytes).setUint32(16, 0xFFFF, endian);
        expect(
          readJpegMetadata(MemoryByteSource(bytes)).failureOrNull,
          MediaFailure.ifd,
        );
      });

      test('$endian metadata and preview use the declared byte order', () {
        final bytes = _dng(endian);
        final source = MemoryByteSource(bytes);
        final metadata = readDngMetadata(source).valueOrNull!;
        expect(metadata.width, 600);
        expect(metadata.height, 400);
        expect(metadata.aspectRatio, '3:2');
        expect(metadata.model, 'GR II');
        expect(metadata.exifOrientation, 6);
        expect(metadata.tv, 2500);
        expect(metadata.iso, 100);
        expect(metadata.hasPosition, isFalse);
        expect(metadata.year, 2026);
        expect(metadata.month, 11);
        expect(metadata.day, 19);
        expect(metadata.hour, 12);
        expect(metadata.minute, 34);
        expect(metadata.second, 56);
        final span = locateDngPreview(source).valueOrNull!;
        expect(span.offset, 500);
        expect(span.length, 4);
        expect(source.read(span.offset, span.length), [255, 216, 255, 217]);
      });

      for (final offset in [0, 511, 0x8000, 0xFFFF, 0x10000]) {
        test('$endian rejects first IFD offset $offset', () {
          final bytes = _dng(endian);
          ByteData.sublistView(bytes).setUint32(4, offset, endian);
          expect(
            DngHeader.parse(MemoryByteSource(bytes)).failureOrNull,
            MediaFailure.ifd,
          );
        });
      }

      test('$endian follows a first IFD at 0x10000, not past it', () {
        for (final (offset, failure) in [
          (0x10000, null),
          (0x10001, MediaFailure.notTiff),
        ]) {
          final small = _dng(endian);
          final bytes = Uint8List(offset + 64)
            ..setRange(0, small.length, small)
            ..setRange(offset, offset + 54, small, 8);
          ByteData.sublistView(bytes).setUint32(4, offset, endian);
          final result = readDngMetadata(MemoryByteSource(bytes));
          expect(result.failureOrNull, failure);
          if (failure == null) expect(result.valueOrNull!.model, 'GR II');
        }
      });

      test('$endian rejects a truncated known external value', () {
        final bytes = _dng(endian);
        // Model has six bytes but only two remain at this offset.
        ByteData.sublistView(bytes).setUint32(18, 510, endian);
        expect(
          readDngMetadata(MemoryByteSource(bytes)).failureOrNull,
          MediaFailure.ifd,
        );
      });

      test('$endian rejects truncated tables and excessive counts', () {
        for (final count in [42, 101, 65535]) {
          final bytes = _dng(endian);
          ByteData.sublistView(bytes).setUint16(8, count, endian);
          expect(
            DngHeader.parse(MemoryByteSource(bytes)).failureOrNull,
            MediaFailure.ifd,
          );
        }
      });

      test('$endian checks callback reads beyond declared model length', () {
        final bytes = _dng(endian);
        ByteData.sublistView(bytes).setUint32(18, 506, endian);
        bytes.setRange(506, 512, 'GR II\u0000'.codeUnits);
        expect(DngHeader.parse(MemoryByteSource(bytes)).valueOrNull, isNotNull);
        expect(
          readDngMetadata(MemoryByteSource(bytes)).failureOrNull,
          MediaFailure.ifd,
        );
      });

      test('$endian returns empty for a zero preview length', () {
        final bytes = _dng(endian);
        ByteData.sublistView(bytes).setUint32(134, 0, endian);
        expect(
          locateDngPreview(MemoryByteSource(bytes)).failureOrNull,
          MediaFailure.empty,
        );
      });
    }
  });

  test('DNG parser respects an explicitly bounded header', () {
    final bytes = Uint8List(0x9000)..setRange(0, 512, _dng(Endian.big));
    ByteData.sublistView(bytes).setUint32(4, 0x8000);
    expect(
      DngHeader.parse(
        MemoryByteSource(bytes),
        headerBytes: 0x8000,
      ).failureOrNull,
      MediaFailure.ifd,
    );
  });

  test('firmware default reaches metadata beyond 32 KiB', () {
    final bytes = Uint8List(headerWindowSize)
      ..setRange(0, 512, _dng(Endian.big))
      ..setRange(0x8000, 0x8006, 'GR II\u0000'.codeUnits);
    ByteData.sublistView(bytes).setUint32(18, 0x8000);
    final source = MemoryByteSource(bytes);
    expect(
      readDngMetadata(source, headerBytes: 0x8000).failureOrNull,
      MediaFailure.ifd,
    );
    final metadata = readDngMetadata(source);
    expect(metadata.valueOrNull!.model, 'GR II');
    final asset = MediaAsset(kind: MediaKind.dng, source: source);
    expect(asset.metadata.valueOrNull!.model, 'GR II');
    expect(asset.part(MediaPart.view).valueOrNull!.read(0, 4), [
      255,
      216,
      255,
      217,
    ]);
    expect(
      () => HeaderWindow.load(source, headerBytes: 0),
      throwsArgumentError,
    );
  });

  test('empty and invalid TIFF are not TIFF; unreadable input fails', () {
    expect(
      readDngMetadata(MemoryByteSource(Uint8List(0))).failureOrNull,
      MediaFailure.notTiff,
    );
    expect(
      readDngMetadata(MemoryByteSource(Uint8List(8))).failureOrNull,
      MediaFailure.notTiff,
    );
    expect(
      readDngMetadata(_Unreadable()).failureOrNull,
      MediaFailure.readFailed,
    );
    expect(
      readJpegMetadata(_Unreadable()).failureOrNull,
      MediaFailure.readFailed,
    );
  });

  for (final maker in MakerNoteKind.values) {
    for (final gps in [false, true]) {
      test('generated DNG and EXIF: maker $maker, GPS $gps', () {
        final fields = ExifFields(
          width: 6,
          height: 4,
          dateTime: DateTime.utc(2026, 11, 19, 12, 34, 56),
          orientation: 8,
          makerNote: maker,
          position: gps ? const ExifPosition(-12.5, -45.5) : null,
        );
        final preview = Uint8List.fromList([255, 216, 255, 217]);
        final dng = buildDng(
          fields: fields,
          rawSamples: Uint8List(24),
          preview: preview,
          previewWidth: 2,
          previewHeight: 2,
          thumbnail: Raster(2, 2),
        );
        final jpeg =
            (BytesBuilder()
                  ..add([255, 216])
                  ..add(buildExifApp1(fields, thumbnail: preview))
                  ..add([255, 219, 0, 2, 255, 217]))
                .takeBytes();
        final dngResult = readDngMetadata(MemoryByteSource(dng));
        final jpegResult = readJpegMetadata(MemoryByteSource(jpeg));
        if (maker == MakerNoteKind.none) {
          expect(dngResult.failureOrNull, MediaFailure.ifd);
          expect(jpegResult.failureOrNull, MediaFailure.ifd);
          return;
        }
        for (final result in [dngResult, jpegResult]) {
          final metadata = result.valueOrNull!;
          expect(metadata.width, 6);
          expect(metadata.height, 4);
          expect(metadata.exifOrientation, 8);
          expect(metadata.fNumberTenths, 28);
          expect(metadata.iso, 100);
          expect(metadata.biasTenths, 0);
          expect(metadata.tv, 2500);
          expect(metadata.model, cameraModel);
          expect(metadata.year, 2026);
          expect(metadata.hasPosition, gps);
          if (gps) {
            // The firmware negates degrees only, not minutes/seconds.
            expect(metadata.latitude, -11.5);
            expect(metadata.longitude, -44.5);
          }
        }
        final span = locateDngPreview(MemoryByteSource(dng)).valueOrNull!;
        expect(dng.sublist(span.offset, span.offset + span.length), preview);
        final thumb = locateThumbnail(MemoryByteSource(jpeg)).valueOrNull!;
        expect(
          jpeg.sublist(thumb.offset, thumb.offset + thumb.length),
          preview,
        );
      });
    }
  }

  test('DNG sample count and EXIF segment capacity are validated', () {
    final fields = ExifFields(
      width: 6,
      height: 4,
      dateTime: DateTime.utc(2026),
    );
    expect(
      () => buildDng(
        fields: fields,
        rawSamples: Uint8List(23),
        preview: Uint8List(0),
        previewWidth: 2,
        previewHeight: 2,
        thumbnail: Raster(2, 2),
      ),
      throwsArgumentError,
    );
    expect(
      () => buildExifApp1(fields, thumbnail: Uint8List(65535)),
      throwsArgumentError,
    );
  });

  test('GPS zero and zero denominators clear the stored position', () {
    expect(packPositionWord(0, 1, 0, 1, 0, 1), isNull);
    expect(packPositionWord(12, 0, 30, 1, 0, 1), isNull);
    expect(packPositionWord(12, 1, 30, 0, 0, 1), isNull);
    expect(packPositionWord(12, 1, 30, 1, 0, 0), isNull);
  });
  group('16-bit rational operands', () {
    // ExposureTime n/1000 and FNumber m/10: the firmware keeps the low 16
    // bits of every numerator and denominator.
    for (final endian in [Endian.big, Endian.little]) {
      for (final (exposure, fNumber, tv, tenths) in [
        (0xFFFF, 0xFFFF, null, null),
        (0x10000, 0x10000 + 28, null, 28),
        (0x10001, 0x1001C, null, 28),
      ]) {
        test('$endian numerators $exposure and $fNumber', () {
          final jpeg = _withRationals(
            _jpeg(endian),
            12,
            endian,
            exposure,
            fNumber,
          );
          final dng = _withRationals(
            _dng(endian),
            0,
            endian,
            exposure,
            fNumber,
          );
          final fromJpeg = readJpegMetadata(MemoryByteSource(jpeg))
              .valueOrNull!;
          final fromDng = readDngMetadata(MemoryByteSource(dng)).valueOrNull!;
          final cutTv = exposureTv(exposure & 0xFFFF, 1000);
          final cutAv = apexFromFNumberTenths(((fNumber & 0xFFFF) * 10) ~/ 10);
          for (final metadata in [fromJpeg, fromDng]) {
            expect(metadata.tv, tv ?? cutTv);
            expect(metadata.av, cutAv);
            if (tenths != null) expect(metadata.fNumberTenths, tenths);
          }
        });
      }
    }
    test('ExposureTime 65537/1000 and FNumber 65564/10', () {
      final dng = _withRationals(_dng(Endian.big), 0, Endian.big, 65537, 65564);
      final metadata = readDngMetadata(MemoryByteSource(dng)).valueOrNull!;
      expect(
        (metadata.tv, metadata.av, metadata.fNumberTenths),
        (10000, 152, 28),
      );
    });
  });

  group('SHORT pixel dimensions', () {
    // A SHORT value read as 32 bits lies in the upper half in a big-endian
    // file; the firmware shifts it down (FUN_a030ffe8, FUN_a0312136).
    for (final (order, endian) in _byteOrders) {
      test('$order 4928x3264 keeps its size and aspect', () {
        final jpeg = _withShortSize(_jpeg(endian), 12, endian, 210, 222);
        final dng = _withShortSize(_dng(endian), 0, endian, 82, 94);
        for (final metadata in [
          readJpegMetadata(MemoryByteSource(jpeg)).valueOrNull!,
          readDngMetadata(MemoryByteSource(dng)).valueOrNull!,
        ]) {
          expect(metadata.width, 4928);
          expect(metadata.height, 3264);
          expect(metadata.aspectRatio, '3:2');
        }
      });
    }
  });

  group('Model trailing spaces', () {
    // FUN_a031b010 scans backward and stops before the first character,
    // so only a text of one character keeps its trailing spaces.
    for (final (order, endian) in _byteOrders) {
      for (final (text, model) in [('G   ', 'G   '), ('GR  ', 'GR')]) {
        test('$order "$text" reads as "$model"', () {
          final jpeg = _jpeg(endian)
            ..setRange(12 + 300, 12 + 306, '$text\u0000\u0000'.codeUnits);
          final dng = _dng(endian)
            ..setRange(300, 306, '$text\u0000\u0000'.codeUnits);
          expect(
            readJpegMetadata(MemoryByteSource(jpeg)).valueOrNull!.model,
            model,
          );
          expect(
            readDngMetadata(MemoryByteSource(dng)).valueOrNull!.model,
            model,
          );
        });
      }
    }
  });

  group('loader refusals', () {
    for (final (order, endian) in _byteOrders) {
      test('$order reads an IFD of 100 entries, not 101 (FUN_a0318d4c)', () {
        // Both tables fit the file, so only the entry cap decides.
        for (final (count, failure) in [(100, null), (101, MediaFailure.ifd)]) {
          final bytes = _withLongIfd0(endian, count);
          expect(
            DngHeader.parse(MemoryByteSource(bytes)).failureOrNull,
            failure,
          );
        }
      });

      for (final (name, jpeg, control, refuse) in _unreadableIfds) {
        test('$order refuses an unreadable $name', () {
          MediaFailure? failureOf(List<_Change> changes) {
            final bytes = jpeg ? _jpeg(endian) : _dng(endian);
            final tiff = ByteData.sublistView(bytes, jpeg ? 12 : 0);
            for (final change in changes) {
              change(tiff, endian);
            }
            // The metadata read consumes the tags the EXIF cases point
            // outside the file.
            final source = MemoryByteSource(bytes);
            return jpeg
                ? readJpegMetadata(source).failureOrNull
                : readDngMetadata(source).failureOrNull;
          }

          expect(failureOf([control]), isNull);
          expect(failureOf([control, refuse]), MediaFailure.ifd);
        });
      }

      // Each declared span below ends past the file, which is the whole
      // window, while every byte the loader uses lies inside it.
      test('$order accepts a DNG maker note declared past the window', () {
        final bytes = _dng(endian);
        ByteData.sublistView(bytes).setUint32(202, 0x10000, endian);
        final source = MemoryByteSource(bytes);
        expect(readDngMetadata(source).valueOrNull!.iso, 100);
        final span = locateDngPreview(source).valueOrNull!;
        expect(source.read(span.offset, span.length), [255, 216, 255, 217]);
      });

      test('$order accepts a JPEG maker note declared past the window', () {
        final bytes = _jpeg(endian);
        ByteData.sublistView(bytes, 12).setUint32(202, 0x10000, endian);
        final source = MemoryByteSource(bytes);
        expect(readJpegMetadata(source).valueOrNull!.width, 600);
        expect(locateThumbnail(source).valueOrNull!.length, 4);
      });

      test('$order accepts preview strips declared past the window', () {
        final bytes = _dng(endian);
        // 200 words each; the first words, at 504 and 508, end the file.
        ByteData.sublistView(bytes)
          ..setUint32(118, 200, endian)
          ..setUint32(122, 504, endian)
          ..setUint32(130, 200, endian)
          ..setUint32(134, 508, endian)
          ..setUint32(504, 500, endian)
          ..setUint32(508, 4, endian);
        final source = MemoryByteSource(bytes);
        final span = locateDngPreview(source).valueOrNull!;
        expect((span.offset, span.length), (500, 4));
        expect(readDngMetadata(source).valueOrNull!.width, 600);
      });

      test('$order follows an EXIF IFD at 0xFFFF, not 0x10000', () {
        for (final (offset, failure) in [
          (0xFFFF, null),
          (0x10000, MediaFailure.ifd),
        ]) {
          final small = _dng(endian);
          final bytes = Uint8List(0x10000 + 64)
            ..setRange(0, small.length, small)
            ..setRange(offset, offset + 54, small, 160);
          ByteData.sublistView(bytes).setUint32(54, offset, endian);
          final result = readDngMetadata(MemoryByteSource(bytes));
          expect(result.failureOrNull, failure);
          if (failure == null) expect(result.valueOrNull!.iso, 100);
        }
      });

      test('$order thumbnail offsets 1 to 0xFFFF count from TIFF', () {
        for (final (value, offset) in [
          (0, 0),
          (1, 12 + 1),
          (0xFFFF, 12 + 0xFFFF),
          (0x10000, 0),
        ]) {
          final bytes = _jpeg(endian);
          ByteData.sublistView(bytes, 12).setUint32(122, value, endian);
          final span = locateThumbnail(MemoryByteSource(bytes)).valueOrNull!;
          expect(span.offset, offset, reason: 'JPEGInterchangeFormat $value');
          expect(span.length, 4);
        }
      });
    }
  });

  group('exposure values off the table', () {
    // The search shared by FUN_a00f21f8, FUN_a00f21fc and FUN_a00f2212: a
    // binary search, the nearer neighbour with a tie going to the larger one,
    // then on to the last row holding that number. It returns the row
    // after that one as row × 8 − 0x2d8, and /info prints the entry at
    // stored / 8 + 90. The expected values are rows of the firmware
    // table at 0xa012ac88: F × 10 at rows 98-110 is 16, 18, 18, 20, 20,
    // 20, 22, 24, 25, 28, 28, 28, 32; ISO at rows 118-123 is 80, 100,
    // 100, 100, 125, 140; compensation × 10 at rows 86-88 is -7, -5, -3
    // and at rows 93-95 is 5, 7, 8.
    for (final (order, endian) in _byteOrders) {
      for (final (fNumber, shown, stored) in [
        // A tie between 16 (row 98) and 18 (rows 99-100): row 101.
        (17, 18, 80),
        // Nearer to 25 (row 106) than to 28: row 107.
        (26, 25, 128),
        // Nearer to 28 (rows 107-109) than to 25: row 110.
        (27, 28, 152),
      ]) {
        test('$order FNumber $fNumber/10 shows ${shown / 10}', () {
          final dng = _withRationals(_dng(endian), 0, endian, 1, fNumber);
          final metadata = readDngMetadata(MemoryByteSource(dng)).valueOrNull!;
          expect((metadata.fNumberTenths, metadata.av), (shown, stored));
        });
      }

      for (final (iso, shown, stored) in [
        // A tie between 80 (row 118) and 100 (rows 119-121): row 122.
        (90, 100, 248),
        // Nearer to 100 than to 125 (row 122): row 122.
        (105, 100, 248),
        // Nearer to 125 than to 100: row 123.
        (120, 125, 256),
      ]) {
        test('$order ISO $iso shows $shown', () {
          final dng = _dng(endian);
          ByteData.sublistView(dng).setUint16(182, iso, endian);
          final metadata = readDngMetadata(MemoryByteSource(dng)).valueOrNull!;
          expect((metadata.iso, metadata.sv), (shown, stored));
        });
      }

      // Ten times ±2/3 is ±6 toward zero, a tie in both cases, so the
      // two signs show different magnitudes.
      for (final (numerator, shown, stored) in [
        // A tie between -7 (row 86) and -5 (row 87): row 88.
        (-2, -5, -24),
        // A tie between 5 (row 93) and 7 (row 94): row 95.
        (2, 7, 32),
      ]) {
        test('$order ExposureBiasValue $numerator/3 shows ${shown / 10}', () {
          final dng = _withBias(endian, numerator, 3);
          final metadata = readDngMetadata(MemoryByteSource(dng)).valueOrNull!;
          expect((metadata.biasTenths, metadata.xv), (shown, stored));
        });
      }
    }
  });

  group('GPS hemisphere and rationals', () {
    // FUN_a031b8a4 and its longitude twin read the hemisphere as one
    // 16-bit number in the file's byte order and compare it with
    // 0x5300 (DAT_a031ba4c) and 0x5700 (0xa031ba5c); the value callbacks
    // read the rationals as big-endian words whatever the byte order.
    // /info negates the degrees only (research/protocol/gr2-http-api.md
    // §6.5), so S 12°30′ shows -11.5.
    for (final (order, endian, refs, latitude, longitude) in [
      ('MM', Endian.big, r'S\0 W\0', -11.5, -44.5),
      ('II', Endian.little, r'S\0 W\0', 12.5, 45.5),
      ('MM', Endian.big, r'N\0 E\0', 12.5, 45.5),
      ('II', Endian.little, r'N\0 E\0', 12.5, 45.5),
      ('MM', Endian.big, r'\0S \0W', 12.5, 45.5),
      ('II', Endian.little, r'\0S \0W', -11.5, -44.5),
    ]) {
      test('$order $refs 12°30′ 45°30′ shows $latitude, $longitude', () {
        final [latitudeRef, longitudeRef] = [
          for (final ref in refs.split(' '))
            ref.replaceAll(r'\0', '\u0000').codeUnits,
        ];
        for (final metadata in _positioned(
          endian,
          latitudeRef: latitudeRef,
          latitude: const [12, 1, 30, 1, 0, 1],
          longitudeRef: longitudeRef,
          longitude: const [45, 1, 30, 1, 0, 1],
        )) {
          expect(metadata.hasPosition, isTrue);
          expect(
            (metadata.latitude, metadata.longitude),
            (latitude, longitude),
          );
        }
      });
    }

    test('II rationals are read as big-endian words', () {
      // Degrees 3/16384 and 1/1024 written little-endian are the words
      // 0x03000000/0x00400000 = 12 and 0x01000000/0x00040000 = 64 to
      // the firmware; minutes 30/1 and seconds 0/1 read alike either way.
      for (final metadata in _positioned(
        Endian.little,
        latitudeRef: 'N\u0000'.codeUnits,
        latitude: const [3, 16384, 30, 1, 0, 1],
        longitudeRef: 'W\u0000'.codeUnits,
        longitude: const [1, 1024, 30, 1, 0, 1],
      )) {
        expect((metadata.latitude, metadata.longitude), (12.5, 64.5));
      }
    });

    // FUN_a030ffe8 runs the four GPS callbacks in table order; the value
    // callbacks clear the position flag only for a missing or zero
    // position (0xa031874c, 0xa0318790), so the longitude, last, decides.
    for (final (name, latitude, longitude, positioned) in [
      (
        'a zero latitude',
        const [0, 1, 0, 1, 0, 1],
        const [45, 1, 0, 1, 0, 1],
        true,
      ),
      (
        'a zero longitude',
        const [12, 1, 0, 1, 0, 1],
        const [0, 1, 0, 1, 0, 1],
        false,
      ),
    ]) {
      test('$name with the other coordinate set: position $positioned', () {
        for (final metadata in _positioned(
          Endian.big,
          latitudeRef: 'N\u0000'.codeUnits,
          latitude: latitude,
          longitudeRef: 'E\u0000'.codeUnits,
          longitude: longitude,
        )) {
          expect(metadata.hasPosition, positioned);
        }
      });
    }
  });

  group('capture date fields after a leading 0', () {
    // FUN_a0044866 takes what follows a leading 0 as octal, each
    // character minus '0' without a digit check: 0: is 10, 0; is 11 and
    // 0A is 17, where a decimal reading stops at the first non-digit.
    for (final (order, endian) in _byteOrders) {
      test('$order 2020:0::02 0;:0A:56 is 2020-10-02 11:17:56', () {
        final dng = _dng(endian)
          ..setRange(400, 419, '2020:0::02 0;:0A:56'.codeUnits);
        final metadata = readDngMetadata(MemoryByteSource(dng)).valueOrNull!;
        expect(
          [
            metadata.year,
            metadata.month,
            metadata.day,
            metadata.hour,
            metadata.minute,
            metadata.second,
          ],
          [2020, 10, 2, 11, 17, 56],
        );
      });
    }
  });
}

/// A change to the fixture's TIFF structure, at offsets from its header.
typedef _Change = void Function(ByteData tiff, Endian endian);

void _keep(ByteData tiff, Endian endian) {}

// Sets the IFD at [at] to 42 entries, a table that ends past the file.
_Change _overlong(int at) =>
    (tiff, endian) => tiff.setUint16(at, 42, endian);

// Writes a one-value RATIONAL entry for [tag] at [at] pointing to
// [pointer]; at 0xFFF0 its value lies past the file.
_Change _rational(int at, int tag, int pointer) =>
    (tiff, endian) => tiff
      ..setUint16(at, tag, endian)
      ..setUint16(at + 2, 5, endian)
      ..setUint32(at + 4, 1, endian)
      ..setUint32(at + 8, pointer, endian);

// Replaces the Orientation entry of IFD0 with a GPS IFD pointer to the
// empty IFD at 464.
void _withGps(ByteData tiff, Endian endian) => tiff
  ..setUint16(22, Tag.gpsIfd, endian)
  ..setUint16(24, 4, endian)
  ..setUint32(30, 464, endian);

// A fifth EXIF entry after the maker note, readable at 448.
void _fifthExifEntry(ByteData tiff, Endian endian) {
  tiff.setUint16(160, 5, endian);
  _rational(210, Tag.exposureBias, 448)(tiff, endian);
}

// The fixture with a fifth EXIF entry, ExposureBiasValue
// [numerator]/[denominator] as an SRATIONAL.
Uint8List _withBias(Endian endian, int numerator, int denominator) {
  final bytes = _dng(endian);
  final tiff = ByteData.sublistView(bytes);
  _fifthExifEntry(tiff, endian);
  tiff
    ..setUint16(212, 10, endian)
    ..setInt32(448, numerator, endian)
    ..setInt32(452, denominator, endian);
  return bytes;
}

// The JPEG and DNG fixtures in [endian] with a GPS IFD (see
// [_withPosition]), as their readers find them.
List<ShotMetadata> _positioned(
  Endian endian, {
  required List<int> latitudeRef,
  required List<int> latitude,
  required List<int> longitudeRef,
  required List<int> longitude,
}) {
  Uint8List position(Uint8List bytes, int base) => _withPosition(
    bytes,
    base,
    endian,
    latitudeRef: latitudeRef,
    latitude: latitude,
    longitudeRef: longitudeRef,
    longitude: longitude,
  );
  return [
    readJpegMetadata(MemoryByteSource(position(_jpeg(endian), 12)))
        .valueOrNull!,
    readDngMetadata(MemoryByteSource(position(_dng(endian), 0))).valueOrNull!,
  ];
}

// Replaces the Orientation entry of IFD0 with a pointer to a GPS IFD at
// 306: the two hemisphere bytes [latitudeRef] and [longitudeRef] in
// their entries, and the six numbers of [latitude] and [longitude] at
// 272 and 360, written in the file's byte order. [base] is the TIFF
// header offset.
Uint8List _withPosition(
  Uint8List bytes,
  int base,
  Endian endian, {
  required List<int> latitudeRef,
  required List<int> latitude,
  required List<int> longitudeRef,
  required List<int> longitude,
}) {
  final tiff = ByteData.sublistView(bytes, base)
    ..setUint16(22, Tag.gpsIfd, endian)
    ..setUint16(24, 4, endian)
    ..setUint32(30, 306, endian)
    ..setUint16(306, 4, endian);
  for (final (at, tag, ref) in [
    (308, Tag.gpsLatitudeRef, latitudeRef),
    (332, Tag.gpsLongitudeRef, longitudeRef),
  ]) {
    tiff
      ..setUint16(at, tag, endian)
      ..setUint16(at + 2, 2, endian)
      ..setUint32(at + 4, 2, endian)
      ..setUint8(at + 8, ref[0])
      ..setUint8(at + 9, ref[1]);
  }
  for (final (at, tag, pointer, words) in [
    (320, Tag.gpsLatitude, 272, latitude),
    (344, Tag.gpsLongitude, 360, longitude),
  ]) {
    tiff
      ..setUint16(at, tag, endian)
      ..setUint16(at + 2, 5, endian)
      ..setUint32(at + 4, 3, endian)
      ..setUint32(at + 8, pointer, endian);
    for (var i = 0; i < 6; i++) {
      tiff.setUint32(pointer + 4 * i, words[i], endian);
    }
  }
  return bytes;
}

// Each IFD the loader reaches through a pointer: the [control] file is
// accepted, and [refuse] then leaves that IFD unreadable. An EXIF IFD
// fails on an entry after its maker note, so that the maker-note check
// does not refuse the file in its place.
final List<(String, bool, _Change, _Change)> _unreadableIfds = [
  ('JPEG IFD1', true, _keep, _overlong(112)),
  ('JPEG EXIF IFD', true, _keep, _rational(210, Tag.pixelXDimension, 0xFFF0)),
  ('JPEG maker-note IFD', true, _keep, _overlong(264)),
  ('JPEG GPS IFD', true, _withGps, _overlong(464)),
  ('DNG raw SubIFD', false, _keep, _overlong(80)),
  ('DNG preview SubIFD', false, _keep, _overlong(112)),
  (
    'DNG third SubIFD',
    false,
    (tiff, endian) => tiff.setUint32(72, 464, endian),
    _overlong(464),
  ),
  (
    'DNG EXIF IFD',
    false,
    _fifthExifEntry,
    _rational(210, Tag.exposureBias, 0xFFF0),
  ),
  ('DNG maker-note IFD', false, _keep, _overlong(264)),
  ('DNG GPS IFD', false, _withGps, _overlong(464)),
];

// The fixture with IFD0 moved to 2048 in a 4 KiB file and given [count]
// entries: its four real ones, then entries of tag 0, which it skips.
Uint8List _withLongIfd0(Endian endian, int count) {
  final small = _dng(endian);
  final bytes = Uint8List(4096)
    ..setRange(0, small.length, small)
    ..setRange(2050, 2050 + 48, small, 10);
  ByteData.sublistView(bytes)
    ..setUint32(4, 2048, endian)
    ..setUint16(2048, count, endian);
  return bytes;
}

const List<(String, Endian)> _byteOrders = [
  ('MM', Endian.big),
  ('II', Endian.little),
];

// Rewrites the fixture's ExposureTime to [exposure]/1000 and turns the
// ISO entry into FNumber [fNumber]/10; [base] is the TIFF header offset.
Uint8List _withRationals(
  Uint8List bytes,
  int base,
  Endian endian,
  int exposure,
  int fNumber,
) {
  ByteData.sublistView(bytes, base)
    ..setUint32(440, exposure, endian)
    ..setUint32(444, 1000, endian)
    ..setUint16(174, Tag.fNumber, endian)
    ..setUint16(176, 5, endian)
    ..setUint32(178, 1, endian)
    ..setUint32(182, 448, endian)
    ..setUint32(448, fNumber, endian)
    ..setUint32(452, 10, endian);
  return bytes;
}

// Rewrites the width and height entries at [widthAt] and [heightAt] as
// SHORT 4928 and 3264; [base] is the TIFF header offset.
Uint8List _withShortSize(
  Uint8List bytes,
  int base,
  Endian endian,
  int widthAt,
  int heightAt,
) {
  final data = ByteData.sublistView(bytes, base);
  for (final (at, value) in [(widthAt, 4928), (heightAt, 3264)]) {
    data
      ..setUint16(at + 2, 3, endian)
      ..setUint32(at + 8, 0, endian)
      ..setUint16(at + 8, value, endian);
  }
  return bytes;
}

// Independent fixed-offset fixture: no production TIFF writer is used.
Uint8List _dng(Endian endian) {
  final bytes = Uint8List(512);
  final data = ByteData.sublistView(bytes);
  void u16(int at, int value) => data.setUint16(at, value, endian);
  void u32(int at, int value) => data.setUint32(at, value, endian);
  void entry(int at, int tag, int type, int count, int value) {
    u16(at, tag);
    u16(at + 2, type);
    u32(at + 4, count);
    if (type == 3 && count == 1) {
      u16(at + 8, value);
    } else {
      u32(at + 8, value);
    }
  }

  bytes[0] = bytes[1] = endian == Endian.big ? 0x4D : 0x49;
  u16(2, 42);
  u32(4, 8);
  u16(8, 4);
  entry(10, Tag.model, 2, 6, 300);
  entry(22, Tag.orientation, 3, 1, 6);
  entry(34, Tag.subIfds, 4, 3, 64);
  entry(46, Tag.exifIfd, 4, 1, 160);
  u32(64, 80);
  u32(68, 112);
  u16(80, 2);
  entry(82, Tag.imageWidth, 4, 1, 600);
  entry(94, Tag.imageLength, 4, 1, 400);
  u16(112, 2);
  entry(114, Tag.stripOffsets, 4, 1, 500);
  entry(126, Tag.stripByteCounts, 4, 1, 4);
  u16(160, 4);
  entry(162, Tag.exposureTime, 5, 1, 440);
  entry(174, Tag.iso, 3, 1, 100);
  entry(186, Tag.dateTimeOriginal, 2, 20, 400);
  entry(198, Tag.makerNote, 7, 14, 256);
  bytes
    ..setRange(256, 264, ricohMakerNoteHead)
    ..setRange(300, 306, 'GR II\u0000'.codeUnits)
    ..setRange(400, 420, '2026:11:19 12:34:56\u0000'.codeUnits);
  u32(440, 1);
  u32(444, 250);
  bytes.setRange(500, 504, [255, 216, 255, 217]);
  return bytes;
}

final class _Unreadable implements ByteSource {
  @override
  int get length => 512;

  @override
  Uint8List read(int offset, int count) =>
      throw const ByteSourceException('synthetic storage failure');
}

Uint8List _jpeg(Endian endian) {
  final tiff = _dng(endian);
  // IFD0's next directory becomes IFD1, with JPEG thumbnail tags.
  final data = ByteData.sublistView(tiff)
    ..setUint32(58, 112, endian)
    ..setUint16(114, Tag.thumbnailOffset, endian)
    ..setUint16(126, Tag.thumbnailLength, endian)
    ..setUint16(160, 6, endian);
  for (final (at, tag, value) in [
    (210, Tag.pixelXDimension, 600),
    (222, Tag.pixelYDimension, 400),
  ]) {
    data
      ..setUint16(at, tag, endian)
      ..setUint16(at + 2, 4, endian)
      ..setUint32(at + 4, 1, endian)
      ..setUint32(at + 8, value, endian);
  }
  return (BytesBuilder()
        ..add([255, 216, 255, 225, 2, 8])
        ..add([69, 120, 105, 102, 0, 0])
        ..add(tiff)
        ..add([255, 219, 0, 2, 255, 217]))
      .takeBytes();
}
