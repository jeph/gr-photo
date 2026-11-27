import 'dart:typed_data';

import 'package:gr2_emulator/src/media/media.dart';
import 'package:test/test.dart';

import 'support/baseline_decoder.dart';

void main() {
  final created = DateTime.utc(2026, 11, 20);
  final fields = ExifFields(width: 96, height: 64, dateTime: created);
  for (final sampling in JpegSubsampling.values) {
    test('generated JPEG decodes with $sampling and configured sizes', () {
      final source = MemoryByteSource(
        generateJpegFile(
          fileName: 'R0010001.JPG',
          fields: fields,
          options: MediaOptions(
            viewLongEdge: 48,
            thumbnailWidth: 32,
            thumbnailHeight: 24,
            subsampling: sampling,
            fullSizeDivisor: 2,
          ),
        ),
      );
      final full = decodeBaselineJpeg(source.bytes);
      expect((full.width, full.height), (48, 32));
      final view = locateView(source).valueOrNull!;
      final preview = decodeBaselineJpeg(source.read(view.offset, view.length));
      expect((preview.width, preview.height), (48, 32));
      final thumb = locateThumbnail(source).valueOrNull!;
      final small = decodeBaselineJpeg(source.read(thumb.offset, thumb.length));
      expect((small.width, small.height), (32, 24));
      expect(full.rgb.toSet().length, greaterThan(20));
    });
  }

  test('a thumbnail too long for APP1 is left out of its file only', () {
    // At this setting R0010001's thumbnail fits the APP1 segment and
    // R0010002's, with other glyphs, does not.
    const options = MediaOptions(
      viewLongEdge: 48,
      thumbnailWidth: 688,
      thumbnailHeight: 516,
      quality: 99,
      subsampling: JpegSubsampling.s420,
      fullSizeDivisor: 64,
    );
    final withGps = ExifFields(
      width: 4928,
      height: 3264,
      dateTime: created,
      position: const ExifPosition(-89.5, -179.5),
    );
    final room = exifThumbnailRoom(withGps);
    final fits = generateThumbnail('R0010001.JPG', options);
    final over = generateThumbnail('R0010002.JPG', options);
    expect(fits.length, lessThanOrEqualTo(room));
    expect(over.length, greaterThan(room));

    final kept = MemoryByteSource(
      generateJpegFile(
        fileName: 'R0010001.JPG',
        fields: withGps,
        options: options,
      ),
    );
    final thumb = locateThumbnail(kept).valueOrNull!;
    expect(kept.read(thumb.offset, thumb.length), fits);

    final whole = MemoryByteSource(
      generateJpegFile(
        fileName: 'R0010002.JPG',
        fields: withGps,
        options: options,
      ),
    );
    final span = locateThumbnail(whole).valueOrNull!;
    expect((span.offset, span.length), (0, whole.length));
    final asset = MediaAsset(kind: MediaKind.jpeg, source: whole);
    final sent = asset.part(MediaPart.thumb).valueOrNull!;
    expect(sent.read(0, sent.length), whole.bytes);
    final view = locateView(whole).valueOrNull!;
    expect(decodeBaselineJpeg(whole.read(view.offset, view.length)).width, 48);
  });

  for (final (width, height) in [
    (0, 0),
    (0, 480),
    (640, 0),
    (-1, 480),
    (640, -1),
    (-1, -1),
  ]) {
    test('nonpositive shape $width x $height uses landscape 3:2', () {
      expect(fitLongEdge(95, width, height), (94, 62));
      expect(fitLongEdge(1, width, height), (2, 2));
      final jpeg = decodeBaselineJpeg(
        generateViewJpeg(
          fileName: 'R0010001.MOV',
          longEdge: 96,
          width: width,
          height: height,
        ),
      );
      expect((jpeg.width, jpeg.height), (96, 64));
      expect(jpeg.rgb.length, 96 * 64 * 3);
    });
  }

  test('valid shapes keep even sizing and orientation', () {
    expect(fitLongEdge(720, 640, 480), (720, 540));
    expect(fitLongEdge(720, 1280, 720), (720, 406));
    expect(fitLongEdge(720, 1920, 1080), (720, 406));
    expect(fitLongEdge(720, 640, 960), (480, 720));
    expect(fitLongEdge(720, 640, 640), (720, 720));
  });

  _placeholderTests();

  test('movie embeds requested JPEG view', () {
    final bytes = generateMovFile(
      fileName: 'R0010001.MOV',
      width: 96,
      height: 64,
      options: const MediaOptions(movieViewLongEdge: 48),
    );
    final source = MemoryByteSource(bytes);
    final view = locateMovView(source).valueOrNull!;
    final jpeg = decodeBaselineJpeg(source.read(view.offset, view.length));
    expect((jpeg.width, jpeg.height), (48, 32));
  });

  test('a movie still too long for the user data is drawn smaller', () {
    // At this edge R0010002's 4:3 still fits the user data and
    // R0010008's, with other glyphs, does not.
    const options = MediaOptions(movieViewLongEdge: 2970);
    Uint8List viewOf(String name) {
      final source = MemoryByteSource(
        generateMovFile(
          fileName: name,
          width: 640,
          height: 480,
          options: options,
        ),
      );
      final span = locateMovView(source).valueOrNull!;
      return source.read(span.offset, span.length);
    }

    final fits = generateViewJpeg(
      fileName: 'R0010002.MOV',
      longEdge: 2970,
      width: 640,
      height: 480,
      options: options,
    );
    final over = generateViewJpeg(
      fileName: 'R0010008.MOV',
      longEdge: 2970,
      width: 640,
      height: 480,
      options: options,
    );
    expect(fits.length, lessThanOrEqualTo(movieViewRoom));
    expect(over.length, greaterThan(movieViewRoom));

    expect(viewOf('R0010002.MOV'), fits);
    final jpeg = decodeBaselineJpeg(viewOf('R0010008.MOV'));
    expect((jpeg.width, jpeg.height), (1484, 1114));
  });
}

void _placeholderTests() {
  for (final (width, height) in [(65535, 1), (1, 65535), (4000, 3)]) {
    test('placeholder view for $width x $height stays drawable', () {
      final jpeg = decodeBaselineJpeg(
        generateViewJpeg(
          fileName: 'R0010001.DNG',
          longEdge: 720,
          width: width,
          height: height,
        ),
      );
      final long = width >= height ? jpeg.width : jpeg.height;
      final short = width >= height ? jpeg.height : jpeg.width;
      expect(long, 720);
      expect(short, 480);
    });
  }
}
