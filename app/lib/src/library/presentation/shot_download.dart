import 'dart:async';

import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/downloads/domain/download_engine.dart';
import 'package:grphoto/src/downloads/domain/download_job.dart';
import 'package:grphoto/src/library/domain/library_model.dart';
import 'package:grphoto/src/library/domain/shot.dart';
import 'package:grphoto/src/shared/format/format.dart';
import 'package:material_ui/material_ui.dart';

/// What a button that downloads one shot shows and does as the
/// [DownloadEngine] is now; worked out again when that changes. A RAW+JPEG
/// pair asks which of its files, also after a failed download, so a failed
/// JPEG never keeps its RAW from being chosen. Saved files can always be
/// downloaded again: the app cannot see whether they are still where they
/// were saved.
final class ShotDownload {
  factory of(
    AppLocalizations l10n, {
    required DownloadEngine engine,
    required String serial,
    required Shot shot,
  }) {
    final files = shot.files;
    final jobs = [
      for (final j in engine.jobs)
        if (j.serial == serial && j.files.any(files.contains)) j,
    ];
    final running = jobs.any((j) => j.state == DownloadState.running);
    final queued = jobs.any((j) => j.state == DownloadState.queued);
    final failed = jobs
        .where((j) => j.state == DownloadState.failed)
        .firstOrNull;
    final (icon, label) = running
        ? (Icons.downloading_rounded, l10n.viewerDownloading)
        : queued
        ? (Icons.schedule_rounded, l10n.viewerQueued)
        : failed != null
        ? (Icons.refresh_rounded, l10n.viewerRetryDownload)
        : engine.areFilesDownloaded(serial, files)
        ? (Icons.check_rounded, l10n.viewerDownloadAgain)
        : (Icons.download_rounded, l10n.viewerDownload);
    return ShotDownload._(engine, serial, shot, failed, running, icon, label);
  }

  const new _(
    this._engine,
    this._serial,
    this._shot,
    this._failed,
    this.running,
    this.icon,
    this.label,
  );

  final DownloadEngine _engine;
  final String _serial;
  final Shot _shot;
  final DownloadJob? _failed;

  /// [DownloadEngine.progress] is this shot's.
  final bool running;
  final IconData icon;
  final String label;

  /// Starts the download, or has a pair's files chosen by [choose]; null with
  /// every file queued already.
  VoidCallback? starter({required Future<void> Function() choose}) {
    final addable = _notQueued(_engine, _serial, _shot.files);
    if (addable.isEmpty) return null;
    if (_shot.isPair) return () => unawaited(choose());
    if (_failed case final failed?) return () => _engine.retry(failed);
    return () => unawaited(_engine.enqueueFiles(_serial, _shot, addable));
  }
}

/// One answer to which files of a pair to download.
typedef DownloadChoice = ({
  /// `jpeg`, `raw` or `both`, for keys.
  String name,
  IconData icon,
  String label,

  /// The files' size once known, or that they are queued.
  String? detail,

  /// The files not queued yet. With none the choice is disabled.
  List<CameraFile> wanted,
});

/// The answers for [shot], a pair ([Shot.isPair]).
List<DownloadChoice> downloadChoices(
  BuildContext context, {
  required DownloadEngine engine,
  required LibraryModel model,
  required String serial,
  required Shot shot,
}) {
  final l10n = context.l10n;
  DownloadChoice choice(
    String name,
    IconData icon,
    String label,
    List<CameraFile> files,
  ) {
    final wanted = _notQueued(engine, serial, files);
    final bytes = model.sizeOf(files);
    return (
      name: name,
      icon: icon,
      label: label,
      detail: wanted.isEmpty
          ? l10n.viewerQueued
          : bytes == null
          ? null
          : formatBytes(context, bytes),
      wanted: wanted,
    );
  }

  return [
    choice('jpeg', Icons.image_outlined, l10n.libraryFormatJpeg, [?shot.jpeg]),
    choice('raw', Icons.raw_on_outlined, l10n.libraryFormatRaw, [?shot.raw]),
    choice(
      'both',
      Icons.collections_outlined,
      l10n.viewerDownloadBoth,
      shot.files,
    ),
  ];
}

List<CameraFile> _notQueued(
  DownloadEngine engine,
  String serial,
  List<CameraFile> files,
) => [
  for (final f in files)
    if (!engine.isFileQueued(serial, f)) f,
];
