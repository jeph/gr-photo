import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/src/connection/domain/camera_link.dart';
import 'package:grphoto/src/connection/domain/idle_disconnect.dart';
import 'package:grphoto/src/downloads/domain/download_engine.dart';
import 'package:grphoto/src/library/domain/library_model.dart';
import 'package:grphoto/src/library/domain/shot.dart';
import 'package:grphoto/src/shared/widgets/image_orientation.dart';

/// The library's models for the current camera, kept for the app's lifetime:
/// the Library and the Cameras screen's card show the same listing and images.
final class LibraryContext {
  new({
    required this.link,
    required this.model,
    required this.images,
    required this.movies,
    required this.engine,
    required this._idle,
  }) {
    engine.addListener(_holdWhileDownloading);
    // The app's engine may already be running a resumed job.
    _holdWhileDownloading();
  }

  final ConnectionLink link;
  final LibraryModel model;
  final CameraImages images;
  final MovieCache movies;

  final DownloadEngine engine;

  late final LibraryGrid grid = LibraryGrid(model, engine);

  /// A running download keeps the camera's Wi-Fi from being left for
  /// lack of use.
  final IdleDisconnect _idle;
  VoidCallback? _release;

  void _holdWhileDownloading() {
    final running = engine.current != null;
    if (running && _release == null) {
      _release = _idle.hold();
    } else if (!running && _release != null) {
      _release!();
      _release = null;
    }
  }

  /// Deletes the cached listing, images and movies of [serial]'s camera. Waits
  /// first for the listing to switch away from it, which writes its listing a
  /// last time.
  Future<void> forgetCamera(String serial) async {
    await model.switched;
    await Future.wait([
      images.forgetCamera(serial),
      movies.forgetCamera(serial),
    ]);
  }

  void dispose() {
    engine.removeListener(_holdWhileDownloading);
    _release?.call();
    _release = null;
    model.dispose();
  }
}

/// What the grid shows of the listing, worked out over the whole card. The
/// Library rebuilds far more often than this changes, so each part is worked
/// out again only when what it is made from does.
final class LibraryGrid {
  new(this._model, this._engine);

  final LibraryModel _model;
  final DownloadEngine _engine;
  final _filtered =
      _Kept<(List<Shot>, LibraryFilter, String?, int), FilteredShots>();
  final _lines = _Kept<(List<Shot>, int, int), GridLines>();
  final _galleryLines = _Kept<(List<Shot>, int, double), GridLines>();

  /// Null without a listing.
  FilteredShots? filtered(LibraryFilter filter) {
    final all = _model.shots;
    if (all == null) return null;
    final serial = _model.serial;
    return _filtered.of(
      (all, filter, serial, _engine.downloadedRevision),
      () => FilteredShots.of(
        all,
        filter,
        (s) => serial != null && _engine.isShotDownloaded(serial, s),
      ),
    );
  }

  /// [shots] are from [filtered].
  GridLines lines(List<Shot> shots, int columns) => _lines.of((
    shots,
    _model.gridRevision,
    columns,
  ), () => _indexed(gridLines(_days(shots), columns)));

  /// As [lines], for a gallery (`galleryLines`).
  GridLines linesOfGallery(List<Shot> shots, double perLine) =>
      _galleryLines.of(
        (shots, _model.gridRevision, perLine),
        () => _indexed(
          galleryLines(_days(shots), ratioOf: ratioOf, perLine: perLine),
        ),
      );

  /// The width of [shot] over its height. The camera tells only which way up
  /// it was held, so a photo it cropped to another shape counts as 3:2.
  double ratioOf(Shot shot) => switch (_model.info(shot.primary)?.orientation) {
    final o? when orientationSwapsAxes(o) => 2 / 3,
    _ => 3 / 2,
  };

  List<DaySection> _days(List<Shot> shots) =>
      daySections(shots, (s) => _model.info(s.primary)?.taken);

  static GridLines _indexed(List<GridLine> lines) => (
    lines: lines,
    indexOf: {for (final (i, line) in lines.indexed) line.id: i},
  );
}

/// The grid's lines top to bottom, and where each is by its [GridLine.id].
typedef GridLines = ({List<GridLine> lines, Map<String, int> indexOf});

/// A value worked out from [K], and worked out again only when that
/// changes. A list in a record [K] counts as changed when it is another
/// list.
final class _Kept<K, V> {
  (K, V)? _last;

  V of(K from, V Function() make) {
    final last = _last;
    if (last != null && last.$1 == from) return last.$2;
    final value = make();
    _last = (from, value);
    return value;
  }
}

final class LibraryCopies implements FileCopies {
  new({required this.images, required this.movies, required this.downloads});

  final CameraImages images;
  final MovieCache movies;
  final DownloadEngine downloads;

  @override
  bool isRecorded(String serial, CameraFile f) =>
      downloads.isFileDownloaded(serial, f);

  @override
  void stale(String serial, CameraFile f) {
    images.forget(serial, f);
    movies.forget(serial, f);
    unawaited(downloads.fileStale(serial, f));
  }

  @override
  void gone(String serial, CameraFile f) {
    stale(serial, f);
    unawaited(downloads.fileGone(serial, f));
  }

  @override
  bool dropUnchecked(CameraLibrary current, CameraFile f) {
    final droppedImages = images.forgetUnlessFrom(current, f);
    return movies.forgetUnlessFrom(current, f) || droppedImages;
  }

  @override
  void checked(
    String serial,
    CameraFile f,
    FileInfo now, {
    required bool vouched,
  }) => unawaited(downloads.checkFile(serial, f, now, vouched: vouched));
}
