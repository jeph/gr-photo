import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/src/downloads/domain/media_saver.dart';

/// Why a job failed; the queue puts it into words.
sealed class DownloadFailure {
  const new();
}

/// Copying a file from the camera failed.
final class DownloadTransferFailed extends DownloadFailure {
  const new(this.reason);
  final TransferFailure reason;
}

/// The photo library or the folder did not take the shot.
final class DownloadSaveFailed extends DownloadFailure {
  const new(this.reason);
  final MediaSaveFailure reason;
}

/// The app stopped while the shot was being saved, so whether it was saved
/// is unknown; retrying saves it again.
final class DownloadSaveInterrupted extends DownloadFailure {
  const new();
}

/// A file of the job left the camera's listing: it was deleted on the
/// camera, or its card was taken out. Retrying asks the camera again, so a
/// card put back still downloads.
final class DownloadFileGone extends DownloadFailure {
  const new();
}
