import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/cameras/domain/camera_presence.dart';
import 'package:grphoto/src/cameras/domain/saved_camera.dart';

/// Whether the scan sees a camera, in words.
enum SeenCamera {
  nearbyOff,
  nearbyOn,
  nearby,
  away,
  looking;

  /// Null when nothing is known: no scan runs (no Bluetooth permission,
  /// Bluetooth off).
  static SeenCamera? of(CameraPresence presence, SavedCamera camera) =>
      switch (presence.of(camera)) {
        Presence.nearbyOff => nearbyOff,
        Presence.nearbyOn => nearbyOn,
        Presence.nearby => nearby,
        Presence.away when presence.settled => away,
        Presence.away when presence.scanning => looking,
        Presence.away => null,
      };

  String text(AppLocalizations l10n) => switch (this) {
    nearbyOff => l10n.camerasPresenceNearbyOff,
    nearbyOn => l10n.camerasPresenceNearbyOn,
    nearby => l10n.camerasPresenceNearby,
    away => l10n.camerasPresenceAway,
    looking => l10n.camerasPresenceLooking,
  };

  String withModel(AppLocalizations l10n, String model) => switch (this) {
    nearbyOff => l10n.camerasPresenceWithModelNearbyOff(model),
    nearbyOn => l10n.camerasPresenceWithModelNearbyOn(model),
    nearby => l10n.camerasPresenceWithModelNearby(model),
    away => l10n.camerasPresenceWithModelAway(model),
    looking => l10n.camerasPresenceWithModelLooking(model),
  };
}
