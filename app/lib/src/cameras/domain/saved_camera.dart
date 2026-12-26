import 'package:flutter/foundation.dart';
import 'package:gr_camera/gr_camera.dart';

@immutable
final class SavedCamera {
  const new({
    required this.paired,
    required this.name,
    required this.pairedAt,
    this.wifiApproved = false,
    this.liveGeotagging = false,
    this.backgroundGeotagging = false,
    this.syncClock = true,
    this.storeLocationInfoPending,
  });

  final GrPairedCamera paired;

  /// Chosen by the user; [defaultName] at first.
  final String name;
  final DateTime pairedAt;

  /// The phone has joined this camera's Wi-Fi through GR Photo, so the OS
  /// approval is in place and joins need no explanation first.
  final bool wifiApproved;

  /// While the camera is on and linked, the phone's location is sent to it.
  final bool liveGeotagging;

  /// Photos downloaded from this camera get the nearest place of the phone's
  /// location history. Stays on, shown as paused, when the permission it
  /// needs is taken away later.
  final bool backgroundGeotagging;

  /// The user's choice; [keepsClock] is what GR Photo does.
  final bool syncClock;

  /// Whether GR Photo keeps the camera's clock on the phone's time: always
  /// with [backgroundGeotagging], which matches a photo to the history by
  /// the time the camera wrote into it.
  bool get keepsClock => syncClock || backgroundGeotagging;

  /// The Store Location Info value still to be written to the camera, as
  /// the switch was flipped while it was off or away; null for none.
  final bool? storeLocationInfoPending;

  /// By the camera's model and firmware as last recorded.
  bool get supportsGeotagging => body.supports(CameraFeature.geotagging);

  /// Whether this camera connects over Wi-Fi alone without Bluetooth (GR II).
  bool get isWifiOnly => paired.isWifiOnly;

  bool get isExperimental => body.supports(CameraFeature.experimental);

  /// Null for Bluetooth cameras.
  String? get wifiSsid => paired.wifiSsid;

  /// Null for Bluetooth cameras.
  String? get wifiPassphrase => paired.wifiPassphrase;

  String get serial => paired.serialNumber;

  /// The model name to show: without "RICOH", as the camera reported it at
  /// pairing. The identity check over Wi-Fi refuses a camera whose
  /// `/v1/props` model differs, so this is the connected camera's model too.
  String? get modelName => _modelOf(paired);

  /// As last recorded.
  CameraBody get body =>
      CameraBody(model: paired.model, firmware: paired.firmwareRevision);

  /// As the camera last reported it.
  String? get firmware => paired.firmwareRevision;

  static String defaultName(GrPairedCamera paired) =>
      _modelOf(paired) ?? 'GR camera';

  static String? _modelOf(GrPairedCamera paired) =>
      stripRicohPrefix(paired.modelName)?.nonEmpty;

  /// [storeLocationInfoPending] is a function so that it can set the value
  /// to null.
  SavedCamera copyWith({
    String? name,
    bool? wifiApproved,
    GrPairedCamera? paired,
    bool? liveGeotagging,
    bool? backgroundGeotagging,
    bool? syncClock,
    bool? Function()? storeLocationInfoPending,
  }) => SavedCamera(
    paired: paired ?? this.paired,
    name: name ?? this.name,
    pairedAt: pairedAt,
    wifiApproved: wifiApproved ?? this.wifiApproved,
    liveGeotagging: liveGeotagging ?? this.liveGeotagging,
    backgroundGeotagging: backgroundGeotagging ?? this.backgroundGeotagging,
    syncClock: syncClock ?? this.syncClock,
    storeLocationInfoPending: storeLocationInfoPending == null
        ? this.storeLocationInfoPending
        : storeLocationInfoPending(),
  );
}

extension on String {
  String? get nonEmpty => isEmpty ? null : this;
}
