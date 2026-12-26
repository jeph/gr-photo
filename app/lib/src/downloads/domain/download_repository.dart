import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/src/downloads/domain/download_job.dart';

/// The download queue and, per camera serial number, the files saved to the
/// phone by their [CameraFile.key], each with what its camera reported of
/// it (null when that is not known).
typedef SavedDownloads = ({
  List<DownloadJob> jobs,
  Map<String, Map<String, FileInfo?>> downloaded,
});

/// Keeps the download queue and the record of downloaded files between runs
/// of the app.
abstract interface class DownloadRepository {
  /// What was saved last; null when nothing was or it cannot be read. The
  /// caller may change the maps. A job saved while [DownloadJob.saving]
  /// comes back with it set.
  Future<SavedDownloads?> load();

  /// Saves what [snapshot] returns once [after] has completed and every
  /// earlier save is done. [snapshot] is called at that moment and read
  /// before anything else runs, so it may return the live queue. A save
  /// that fails goes to the debug log and to [flush]; later ones still run.
  void save(SavedDownloads Function() snapshot, {required Future<void> after});

  /// Completes when every save so far has finished; fails when the latest
  /// one did.
  Future<void> flush();
}
