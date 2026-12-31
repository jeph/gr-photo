import 'package:flutter/widgets.dart';
import 'package:grphoto/src/library/domain/library_model.dart';
import 'package:grphoto/src/library/domain/shot.dart';
import 'package:grphoto/src/library/presentation/shot_format_label.dart';
import 'package:grphoto/src/shared/format/format.dart';

/// What the details of a shot say, in words. A fact the camera has not told
/// yet is `…`, and one it doesn't tell (a GR II has no file sizes) is `—`.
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
    final unknown = info == null ? '…' : '—';
    final sizesTold = shot.files.every((file) => model.info(file) != null);
    return ShotFacts._(
      format: formatLabel(context, shot.format),
      size: size != null
          ? formatBytes(context, size)
          : sizesTold
          ? '—'
          : '…',
      length: !shot.isVideo
          ? null
          : duration == null
          ? unknown
          : formatDuration(context, duration),
      taken: taken == null
          ? unknown
          : formatDayTime(context, taken, DateTime.now()),
    );
  }

  final String format;

  /// Of all the shot's files together.
  final String size;

  /// Null for a photo.
  final String? length;

  final String taken;
}
