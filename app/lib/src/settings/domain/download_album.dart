import 'package:grphoto/src/settings/domain/settings.dart';

/// The photo library album downloads are saved to while the user has
/// picked no folder.
final class DownloadAlbum {
  const new({required this._settings, required this._buildAlbum});

  final SettingsController _settings;

  /// This build's own album (`DownloadEngine.albumFor`).
  final String _buildAlbum;

  /// The album the user named, or this build's own.
  String get name => _settings.albumName ?? _buildAlbum;
}
