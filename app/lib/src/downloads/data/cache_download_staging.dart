import 'dart:io';

import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/src/downloads/domain/download_staging.dart';

/// [DownloadStaging] in `<cacheDir>/downloads/<job>/`.
final class CacheDownloadStaging implements DownloadStaging {
  const new(this._cacheDir);

  final Directory _cacheDir;

  Directory _folder(String jobId) =>
      Directory('${_cacheDir.path}/downloads/$jobId');

  @override
  Future<List<String>> copy(
    String jobId,
    List<CameraFile> files,
    CameraLibrary camera, {
    required void Function(int bytes, int index, int received, int? total)
    onProgress,
    void Function()? afterFile,
    Future<Object>? abort,
  }) async {
    final copies = await camera.downloadFiles(
      files,
      _folder(jobId),
      onProgress: onProgress,
      afterFile: afterFile,
      abort: abort,
    );
    return [for (final copy in copies) copy.path];
  }

  @override
  Future<void> delete(String jobId) async {
    try {
      final dir = _folder(jobId);
      if (dir.existsSync()) await dir.delete(recursive: true);
    } on FileSystemException {
      // A leftover in the cache directory is harmless.
    }
  }
}
