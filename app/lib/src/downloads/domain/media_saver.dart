import 'package:grphoto/src/downloads/domain/save_destination.dart';

/// Saves downloaded camera files on the phone: into its photo library or
/// into a folder the user picked.
abstract interface class MediaSaver {
  /// Saves the files of one shot to [to]: all of them or none. [paths]
  /// names a JPEG, a DNG, both halves of a RAW+JPEG pair (same base name),
  /// or one movie. Throws [MediaSaveException].
  Future<void> saveShot(List<String> paths, {required SaveDestination to});

  /// Asks the user for a folder with the system's folder picker and keeps
  /// access to it until [forgetFolder]. Null when the user picked none.
  /// Throws [MediaSaveException] when the platform has no picker or could
  /// not keep access to the folder.
  Future<SaveFolder?> pickFolder();

  /// Gives up the access [pickFolder] took to [folder]. Throws
  /// [MediaSaveException] when the platform could not be asked.
  Future<void> forgetFolder(SaveFolder folder);

  /// Opens the folder that [to] is in the computer's file manager. Throws
  /// [MediaSaveException] when the folder is not there any more, and on a
  /// phone, which has nothing to show it in.
  Future<void> showFolder(SaveDestination to);
}

enum MediaSaveFailure {
  /// The user has not allowed GR Photo to add to the photo library.
  permissionDenied,

  /// The folder the user picked can no longer be written to: GR Photo's
  /// access to it is gone, or the folder was deleted or its storage is not
  /// there.
  folderUnavailable,

  /// The files are not one shot GR Photo can save, or the platform cannot
  /// save them.
  unsupported,

  /// The platform failed to save.
  failed,
}

final class MediaSaveException implements Exception {
  const new(this.failure, [this.detail]);

  final MediaSaveFailure failure;

  /// For the debug log, never shown to the user.
  final String? detail;

  /// No shot can be saved until the user acts: every save would fail the
  /// same way.
  bool get blocksEverySave =>
      failure == MediaSaveFailure.permissionDenied ||
      failure == MediaSaveFailure.folderUnavailable;

  @override
  String toString() => 'MediaSaveException(${failure.name}): $detail';
}
