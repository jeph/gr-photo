import 'dart:typed_data';

import 'package:gr2_emulator/src/media/dng.dart';
import 'package:gr2_emulator/src/media/exif.dart';
import 'package:gr2_emulator/src/media/jpeg_encoder.dart';
import 'package:gr2_emulator/src/media/media_options.dart';
import 'package:gr2_emulator/src/media/mov.dart';
import 'package:gr2_emulator/src/media/movie_clip.dart';
import 'package:gr2_emulator/src/media/mpf.dart';
import 'package:gr2_emulator/src/media/test_card.dart';

/// The size of a picture of [longEdge] pixels along the longer side and
/// the shape of [width] × [height] along the other, both rounded to an
/// even number of pixels. A nonpositive width or height gets a landscape
/// 3:2 placeholder before any aspect division. A positive shape so extreme
/// that the shorter side would fall below 16 pixels gets a 3:2 placeholder
/// of the same orientation instead \[design\].
(int, int) fitLongEdge(int longEdge, int width, int height) {
  final long = longEdge < 2 ? 2 : longEdge & ~1;
  int even(num value) {
    final rounded = (value / 2).round() * 2;
    return rounded < 2 ? 2 : rounded;
  }

  // Raw property controls can supply an invalid shape (including 0 x 0).
  // 3:2 uses no more preview area than the 4:3 startup admission sample.
  if (width <= 0 || height <= 0) return (long, even(long * 2 / 3));

  int other(int longSide, int shortSide) {
    final fitted = even(long * shortSide / longSide);
    return fitted < 16 && fitted < long ? even(long * 2 / 3) : fitted;
  }

  return width >= height
      ? (long, other(width, height))
      : (other(height, width), long);
}

Uint8List _card(
  int width,
  int height,
  String fileName,
  String part,
  MediaOptions options,
) => encodeJpeg(
  drawTestCard(
    width: width,
    height: height,
    lines: [fileName, '$part ${width}X$height'],
  ),
  quality: options.quality,
  subsampling: options.subsampling,
);

int _divided(int pixels, MediaOptions options) {
  final divided = pixels ~/ options.fullSizeDivisor;
  return divided < 16 ? 16 : divided;
}

/// A JPEG file as the camera stores one, for a picture named [fileName]
/// with the metadata [fields]: a full-size test card, the EXIF segment
/// with a thumbnail, and an MPF index with a second, smaller card for
/// `view`. Each card shows the file name and its own part and size
/// (`FULL`, `VIEW`, `THUMB`).
///
/// With [withView] off the file has no MPF segment, as a JPEG from
/// another camera: `size=view` then closes the connection
/// (research/protocol/gr2-http-api.md §6.4).
///
/// \[design\] A thumbnail longer than the APP1 segment leaves room for
/// ([exifThumbnailRoom]; its size depends on the name drawn on it) is
/// left out: IFD1 then states the file's length and no offset, so the
/// loader sends the whole file for `thumb`, from file offset 0
/// (research/protocol/gr2-http-api.md §6.3; [locateThumbnail]).
Uint8List generateJpegFile({
  required String fileName,
  required ExifFields fields,
  MediaOptions options = const MediaOptions(),
  bool withView = true,
}) {
  final (viewWidth, viewHeight) = fitLongEdge(
    options.viewLongEdge,
    fields.width,
    fields.height,
  );
  final primary = _card(
    _divided(fields.width, options),
    _divided(fields.height, options),
    fileName,
    'FULL',
    options,
  );
  final view = withView
      ? _card(viewWidth, viewHeight, fileName, 'VIEW', options)
      : null;
  Uint8List assemble(Uint8List app1) =>
      buildCameraJpeg(primary: primary, app1: app1, view: view);
  final thumbnail = generateThumbnail(fileName, options);
  if (thumbnail.length <= exifThumbnailRoom(fields)) {
    return assemble(buildExifApp1(fields, thumbnail: thumbnail));
  }
  // The length value does not change the segment's size.
  final length = assemble(buildExifApp1(fields, fileLength: 0)).length;
  return assemble(buildExifApp1(fields, fileLength: length));
}

/// The EXIF thumbnail [generateJpegFile] draws for [fileName].
Uint8List generateThumbnail(String fileName, MediaOptions options) => _card(
  options.thumbnailWidth,
  options.thumbnailHeight,
  fileName,
  'THUMB',
  options,
);

/// A DNG file for a picture named [fileName] with the metadata [fields]:
/// a raw test card ([mosaicOf]), a preview JPEG for `view` and a small
/// thumbnail ([buildDng]).
Uint8List generateDngFile({
  required String fileName,
  required ExifFields fields,
  MediaOptions options = const MediaOptions(),
}) {
  final width = _divided(fields.width, options);
  final height = _divided(fields.height, options);
  final (previewWidth, previewHeight) = fitLongEdge(
    options.dngPreviewLongEdge,
    width,
    height,
  );
  return buildDng(
    fields: ExifFields(
      width: width,
      height: height,
      dateTime: fields.dateTime,
      orientation: fields.orientation,
      exposureNumerator: fields.exposureNumerator,
      exposureDenominator: fields.exposureDenominator,
      fNumberTenths: fields.fNumberTenths,
      iso: fields.iso,
      biasTenths: fields.biasTenths,
      position: fields.position,
      makerNote: fields.makerNote,
    ),
    rawSamples: mosaicOf(
      drawTestCard(
        width: width,
        height: height,
        lines: [fileName, 'RAW ${width}X$height'],
      ),
    ),
    preview: _card(previewWidth, previewHeight, fileName, 'VIEW', options),
    previewWidth: previewWidth,
    previewHeight: previewHeight,
    thumbnail: drawTestCard(
      width: options.thumbnailWidth,
      height: options.thumbnailHeight,
      lines: [fileName, 'THUMB'],
    ),
  );
}

/// A JPEG of [longEdge] pixels along the longer side and the shape of
/// [width] × [height], showing [fileName] and its own size: the `view`
/// image of a generated movie, and what an imported DNG or movie without
/// a readable one serves for `view` \[design\].
Uint8List generateViewJpeg({
  required String fileName,
  required int longEdge,
  required int width,
  required int height,
  MediaOptions options = const MediaOptions(),
}) {
  final (viewWidth, viewHeight) = fitLongEdge(longEdge, width, height);
  return _card(viewWidth, viewHeight, fileName, 'VIEW', options);
}

/// A movie file named [fileName] of [width] × [height] pixels: the fixed
/// clip [movieClip] with a still showing the name for `view` in its
/// `RTHU` atom ([movieWithView]).
///
/// \[design\] Only the still has the movie's shape; the clip is the same
/// for every movie, whatever its size or recording time.
///
/// \[design\] A still longer than the movie's user data leaves room for
/// ([movieViewRoom]; its size depends on the name drawn on it) would make
/// `size=view` answer the 404 page, so it is drawn again at half the
/// long edge until it fits. The configuration refuses a
/// [MediaOptions.movieViewLongEdge] whose 4:3 still for `R0010002.MOV`
/// does not fit, so only a few names near that limit get a smaller one.
Uint8List generateMovFile({
  required String fileName,
  required int width,
  required int height,
  MediaOptions options = const MediaOptions(),
}) {
  // A still of a few pixels always fits, so the halving ends.
  for (var longEdge = options.movieViewLongEdge; ; longEdge ~/= 2) {
    final (viewWidth, viewHeight) = fitLongEdge(longEdge, width, height);
    if (leastJpegBytes(viewWidth, viewHeight) > movieViewRoom) continue;
    final view = _card(viewWidth, viewHeight, fileName, 'VIEW', options);
    if (view.length <= movieViewRoom) return movieWithView(view);
  }
}
