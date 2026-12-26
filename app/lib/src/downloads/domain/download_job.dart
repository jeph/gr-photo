import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/src/downloads/domain/download_failure.dart';
import 'package:grphoto/src/library/domain/shot.dart';

enum DownloadState {
  /// Waiting for its turn, for its camera to connect, or for
  /// `DownloadEngine.resume`.
  queued,
  running,

  /// Stopped by an error; `DownloadEngine.retry` queues it again.
  failed,
}

/// One shot's files in the download queue. Only the `DownloadEngine`
/// changes it.
final class DownloadJob {
  new({
    required this.id,
    required this.serial,
    required this.shot,
    required List<CameraFile> files,
    this.state = DownloadState.queued,
    this.failure,
    this.saving = false,
  }) : _files = List.unmodifiable(files);

  final String id;

  /// The camera the files are on.
  final String serial;
  final Shot shot;
  List<CameraFile> _files;
  DownloadState state;

  /// Why the job failed.
  DownloadFailure? failure;

  /// The files this job saves: the kinds asked for, for a pair one or
  /// both halves. Unmodifiable.
  List<CameraFile> get files => _files;
  set files(List<CameraFile> value) => _files = List.unmodifiable(value);

  bool get active => state != DownloadState.failed;

  /// The shot is being handed to the `MediaSaver`. Saved with the queue
  /// before the hand-over, so a restart after a crash in it knows the save
  /// may have happened.
  bool saving;

  /// The link the job's staged copies were made on. A copy from an earlier
  /// link may be of another file than the one now at its path (another
  /// card, a file deleted and shot again).
  CameraLibrary? copiedOn;
}
