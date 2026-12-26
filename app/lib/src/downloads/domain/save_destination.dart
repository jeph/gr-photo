/// Where a downloaded shot is saved: the phone's photo library
/// ([SaveToAlbum]) or a folder the user picked ([SaveFolder]).
sealed class SaveDestination {
  const new();
}

/// The phone's photo library, in the album called [name], which is created
/// when the library has none of that name. iOS stores a RAW+JPEG pair as
/// one Photos asset (JPEG primary, DNG alternate) and leaves the shot out
/// of the album unless GR Photo has full access to Photos; Android writes
/// one MediaStore entry per file under `Pictures/<name>`.
final class SaveToAlbum extends SaveDestination {
  const new(this.name);

  final String name;
}

/// A folder the user picked with the system's folder picker
/// (`MediaSaver.pickFolder`), where shots are written as plain files: on
/// Android a document tree of the Storage Access Framework, on iOS a
/// folder of the Files app, either of which may belong to a cloud storage
/// app. Nothing promises that the phone's photo app shows what is saved
/// there (`research/saving-downloads.md`).
final class SaveFolder extends SaveDestination {
  const new({required this.id, required this.name});

  /// What the platform knows the folder by; means nothing to the app.
  final String id;

  /// The folder's name as the platform shows it, for Settings.
  final String name;
}
