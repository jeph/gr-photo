import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/geotag/domain/geotag_need.dart';

/// The text of the phone's notice while live geotagging runs.
String geotagStatusText(AppLocalizations l10n, GeotagStatus status) =>
    switch (status) {
      GeotagStatus.off => l10n.geotagLiveSubtitle,
      GeotagStatus.unsupported => l10n.geotagStatusUnsupported,
      GeotagStatus.permissionDenied => l10n.geotagStatusPermissionDenied,
      GeotagStatus.preciseNeeded => l10n.geotagStatusPreciseNeeded,
      GeotagStatus.locationOff => l10n.geotagStatusLocationOff,
      GeotagStatus.needsApp => l10n.geotagStatusNeedsApp,
      GeotagStatus.waitingForCamera => l10n.geotagStatusWaitingForCamera,
      GeotagStatus.offOnCamera => l10n.geotagStatusOffOnCamera,
      // The user has nothing to do while the phone finds its position, so
      // it reads as running.
      GeotagStatus.waitingForLocation ||
      GeotagStatus.sending => l10n.geotagStatusSending,
    };

/// What holds live geotagging up that the user can put right. Null while it
/// runs or only waits (for the camera to be on and in reach, or for a
/// position).
String? geotagProblemText(AppLocalizations l10n, GeotagStatus status) =>
    switch (status) {
      GeotagStatus.permissionDenied ||
      GeotagStatus.preciseNeeded ||
      GeotagStatus.locationOff ||
      GeotagStatus.needsApp ||
      GeotagStatus.offOnCamera => geotagStatusText(l10n, status),
      GeotagStatus.off ||
      GeotagStatus.unsupported ||
      GeotagStatus.waitingForCamera ||
      GeotagStatus.waitingForLocation ||
      GeotagStatus.sending => null,
    };

String geotagNeedText(AppLocalizations l10n, GeotagNeed need) => switch (need) {
  GeotagNeed.phoneLocation => l10n.geotagStatusLocationOff,
  GeotagNeed.permission => l10n.geotagStatusPermissionDenied,
  GeotagNeed.precise => l10n.geotagStatusPreciseNeeded,
  GeotagNeed.always => l10n.geotagNeedAlways,
};
