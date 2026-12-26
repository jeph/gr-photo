import 'package:flutter/foundation.dart';
import 'package:gr_camera/gr_camera.dart';

/// A paired camera as the app keeps it.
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

  /// Reads what [toJson] writes. The geotagging fields are missing from
  /// files written before GR Photo had geotagging, and take their defaults
  /// then.
  factory fromJson(Map<String, Object?> json) {
    final pending = json['storeLocationInfoPending'];
    return SavedCamera(
      paired: GrPairedCamera.fromJson(json['paired']! as Map<String, Object?>),
      name: json['name']! as String,
      pairedAt: DateTime.parse(json['pairedAt']! as String),
      wifiApproved: json['wifiApproved'] == true,
      liveGeotagging: json['liveGeotagging'] == true,
      backgroundGeotagging: json['backgroundGeotagging'] == true,
      syncClock: json['syncClock'] != false,
      storeLocationInfoPending: pending is bool ? pending : null,
    );
  }

  final GrPairedCamera paired;

  /// Shown in the camera pill; defaults to the model without "RICOH".
  final String name;
  final DateTime pairedAt;

  /// The phone has joined this camera's Wi-Fi through GR Photo, so the OS
  /// approval is in place and joins need no explanation first.
  final bool wifiApproved;

  /// Live geotagging is on for this camera: while it is on and linked, the
  /// phone's location is sent to it. Off until the user flips the switch
  /// on the camera's card.
  final bool liveGeotagging;

  /// Background geotagging is on for this camera: the photos downloaded
  /// from it get the nearest place of the phone's location history. Off
  /// until the user flips the switch in the camera's details; it stays on
  /// when the permission it needs is taken away later, and is shown as
  /// paused then.
  final bool backgroundGeotagging;

  /// Keep the camera's clock on the phone's time, as the user chose it.
  /// [keepsClock] is what GR Photo does.
  final bool syncClock;

  /// Whether GR Photo keeps the camera's clock on the phone's time: the
  /// user's choice ([syncClock]), and always with [backgroundGeotagging],
  /// which matches a photo to the history by the time the camera wrote
  /// into it.
  bool get keepsClock => syncClock || backgroundGeotagging;

  /// The value of the camera's Store Location Info that GR Photo still has
  /// to write, because the switch was flipped while the camera was off or
  /// away; null when nothing is waiting.
  final bool? storeLocationInfoPending;

  /// Whether this camera can be sent a location at all
  /// ([CameraFeature.geotagging]), by its model and firmware as last
  /// recorded.
  bool get supportsGeotagging => body.supports(CameraFeature.geotagging);

  /// Whether this camera connects over Wi-Fi alone without Bluetooth (GR II).
  bool get isWifiOnly => paired.isWifiOnly;

  /// Whether support for this camera is still experimental (GR II).
  bool get isExperimental => body.supports(CameraFeature.experimental);

  /// Saved Wi-Fi network name for Wi-Fi-only cameras; null for BLE cameras.
  String? get wifiSsid => paired.wifiSsid;

  /// Saved Wi-Fi passphrase for Wi-Fi-only cameras; null for BLE cameras.
  String? get wifiPassphrase => paired.wifiPassphrase;

  String get serial => paired.serialNumber;

  /// The model name to show: without "RICOH", as the camera reported it at
  /// pairing. The identity check over Wi-Fi refuses a camera whose
  /// `/v1/props` model differs, so this is the connected camera's model too.
  String? get modelName => _modelOf(paired);

  /// The camera's model and firmware as last recorded, for what it
  /// supports ([CameraFeature]).
  CameraBody get body =>
      CameraBody(model: paired.model, firmware: paired.firmwareRevision);

  /// Firmware version as the camera last reported it over Bluetooth.
  String? get firmware => paired.firmwareRevision;

  /// Default display name for a newly paired camera.
  static String defaultName(GrPairedCamera paired) =>
      _modelOf(paired) ?? 'GR camera';

  static String? _modelOf(GrPairedCamera paired) =>
      stripRicohPrefix(paired.modelName)?.nonEmpty;

  /// This camera with the given fields replaced. [storeLocationInfoPending]
  /// is a function so that it can set the value to null.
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

  Map<String, Object?> toJson() => {
    'paired': paired.toJson(),
    'name': name,
    'pairedAt': pairedAt.toUtc().toIso8601String(),
    if (wifiApproved) 'wifiApproved': true,
    if (liveGeotagging) 'liveGeotagging': true,
    if (backgroundGeotagging) 'backgroundGeotagging': true,
    if (!syncClock) 'syncClock': false,
    'storeLocationInfoPending': ?storeLocationInfoPending,
  };
}

extension on String {
  String? get nonEmpty => isEmpty ? null : this;
}
