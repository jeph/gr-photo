import 'package:grphoto/src/connection/domain/camera_wifi_service.dart';
import 'package:grphoto/src/settings/domain/settings.dart';
import 'package:grphoto/src/settings/presentation/settings_l10n.dart';

/// Words [CameraWifiNotice]s in the language [settings] has at each call.
CameraWifiNoticeText cameraWifiNoticeText(SettingsController settings) =>
    ({required connected, required countdown, required cameraName}) {
      final l10n = settingsL10n(settings);
      return CameraWifiNotice(
        title: connected
            ? l10n.cameraWifiNoticeTitle
            : l10n.cameraWifiNoticeJoiningTitle,
        text: countdown == null
            ? ''
            : l10n.cameraWifiNoticeText(countdown.inMinutes),
        cameraName: cameraName,
        disconnectLabel: l10n.connectionSheetDisconnect,
        channelName: l10n.cameraWifiNoticeChannel,
      );
    };
