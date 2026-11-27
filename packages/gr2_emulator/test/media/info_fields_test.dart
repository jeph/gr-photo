import 'dart:typed_data';

import 'package:gr2_emulator/src/media/byte_source.dart';
import 'package:gr2_emulator/src/media/exif.dart';
import 'package:gr2_emulator/src/media/shot_metadata.dart';
import 'package:test/test.dart';

/// The metadata the reader gets from a JPEG whose EXIF states
/// [orientation] and a pixel size of [width] × [height].
ShotMetadata _read({int orientation = 1, int width = 6, int height = 4}) {
  final fields = ExifFields(
    width: width,
    height: height,
    dateTime: DateTime.utc(2026, 11, 27),
    orientation: orientation,
  );
  final thumbnail = Uint8List.fromList([255, 216, 255, 217]);
  final jpeg =
      (BytesBuilder()
            ..add([255, 216])
            ..add(buildExifApp1(fields, thumbnail: thumbnail))
            ..add([255, 219, 0, 2, 255, 217]))
          .takeBytes();
  return readJpegMetadata(MemoryByteSource(jpeg)).valueOrNull!;
}

void main() {
  // `FUN_a031c534` keeps EXIF 1/3/6/8 as 1/3/2/4 and anything else as 1;
  // `FUN_a02bd418` prints 2/3/4 as 6/3/8 and anything else as 1
  // (research/protocol/gr2-http-api.md §6.5).
  group('/info orientation of the file EXIF orientation', () {
    for (final (exif, code, shown) in [
      (1, 1, 1),
      (3, 3, 3),
      (6, 2, 6),
      (8, 4, 8),
      (2, 1, 1),
      (5, 1, 1),
      (0, 1, 1),
    ]) {
      test('EXIF $exif keeps $code and shows $shown', () {
        final metadata = _read(orientation: exif);
        expect(metadata.orientationCode, code);
        expect(metadata.exifOrientation, shown);
      });
    }
  });

  // `FUN_a00de4ba`: the exact ratios first, then the largest
  // whole-number measure, `4:3` when no measure is strictly largest.
  group('/info aspectRatio of the stated pixel size', () {
    for (final (width, height, ratio) in [
      (3264, 3264, '1:1'),
      (600, 400, '3:2'),
      (1920, 1080, '16:9'),
      (4352, 3264, '4:3'),
      // The default GR II still is not an exact 3:2 (9856 against 9792).
      (4928, 3264, '3:2'),
      (1920, 1081, '16:9'),
      (100, 99, '1:1'),
      (4000, 3001, '4:3'),
      // 3:2 and 16:9 measure 2 each: no winner.
      (6, 2, '4:3'),
      (0, 3264, ''),
      (4928, 0, ''),
    ]) {
      test('$width × $height is "$ratio"', () {
        expect(_read(width: width, height: height).aspectRatio, ratio);
      });
    }
  });
}
