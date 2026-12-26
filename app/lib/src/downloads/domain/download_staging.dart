import 'package:gr_camera/gr_camera.dart';

/// Keeps the copies a job makes of its camera files on the phone until the
/// shot is saved, each job's apart from the others'.
abstract interface class DownloadStaging {
  /// Copies [files] from [camera] for the job [jobId] and returns the paths
  /// of the copies, in the order of [files]. A file copied in full by an
  /// earlier call is kept as it is. [onProgress], [afterFile] and [abort]
  /// are those of [CameraLibrary.downloadFiles], and so are the errors.
  Future<List<String>> copy(
    String jobId,
    List<CameraFile> files,
    CameraLibrary camera, {
    required void Function(int bytes, int index, int received, int? total)
    onProgress,
    void Function()? afterFile,
    Future<Object>? abort,
  });

  /// Deletes the copies of the job [jobId]. Copies that cannot be deleted
  /// stay without an error, since a leftover is harmless.
  Future<void> delete(String jobId);
}
