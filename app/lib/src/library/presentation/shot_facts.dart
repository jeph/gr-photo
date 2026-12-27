import 'package:flutter/widgets.dart';
import 'package:grphoto/src/library/domain/library_model.dart';
import 'package:grphoto/src/library/domain/shot.dart';
import 'package:grphoto/src/library/presentation/shot_format_label.dart';
import 'package:grphoto/src/shared/format/format.dart';

/// What the details of a shot say, in words. A fact the camera has not told
/// yet is `…`.
final class ShotFacts {
  const new _({
    required this.format,
    required this.size,
    required this.length,
    required this.taken,
  });

  factory of(BuildContext context, Shot shot, LibraryModel model) {
    final size = model.sizeOf(shot.files);
    final info = model.info(shot.primary);
    final duration = info?.duration;
    final taken = info?.taken;
    return ShotFacts._(
      format: formatLabel(context, shot.format),
      size: size == null ? _unknown : formatBytes(context, size),
      length: !shot.isVideo
          ? null
          : duration == null
          ? _unknown
          : formatDuration(context, duration),
      taken: taken == null
          ? _unknown
          : formatDayTime(context, taken, DateTime.now()),
    );
  }

  static const _unknown = '…';

  final String format;

  /// Of all the shot's files together.
  final String size;

  /// Null for a photo.
  final String? length;

  final String taken;
}
