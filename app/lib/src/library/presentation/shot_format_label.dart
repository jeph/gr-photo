import 'package:flutter/widgets.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/library/domain/shot.dart';

/// `JPEG`, `RAW`, `RAW+JPEG`, `Video`.
String formatLabel(BuildContext context, ShotFormat f) => switch (f) {
  ShotFormat.jpeg => context.l10n.libraryFormatJpeg,
  ShotFormat.raw => context.l10n.libraryFormatRaw,
  ShotFormat.rawJpeg => context.l10n.libraryFormatRawJpeg,
  ShotFormat.video => context.l10n.libraryFormatVideo,
};
