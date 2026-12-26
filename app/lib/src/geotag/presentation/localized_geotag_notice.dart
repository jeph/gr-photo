import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/src/geotag/domain/geotag_notice_text.dart';
import 'package:grphoto/src/geotag/presentation/geotag_text.dart';
import 'package:grphoto/src/settings/domain/settings.dart';
import 'package:grphoto/src/settings/presentation/settings_l10n.dart';

/// Words the notice with the app's messages, looked up at each call so
/// that they follow the language in Settings and the phone's.
final class LocalizedGeotagNotice implements GeotagNoticeText {
  const new(this._settings);

  final SettingsController _settings;

  @override
  String get language => settingsL10n(_settings).localeName;

  @override
  LocationRunNotice notice({
    required String serial,
    required String cameraName,
    required GeotagStatus status,
  }) {
    final l10n = settingsL10n(_settings);
    return LocationRunNotice(
      run: serial,
      title: l10n.geotagNoticeTitle(cameraName),
      text: geotagStatusText(l10n, status),
      stopLabel: l10n.geotagNoticeStop,
      channel: l10n.geotagNoticeChannel,
    );
  }
}
