import 'dart:async';

import 'package:gr_camera/src/environment.dart';
import 'package:gr_protocol/gr_protocol.dart';

/// Progress stages of [WifiCameraSetup.start].
enum WifiSetupStage {
  /// Joining the camera's Wi-Fi access point.
  joining,

  /// Reaching `GET /v1/props` to confirm the camera is a GR II and read its
  /// serial number and firmware version.
  verifying,
}

/// Why [WifiCameraSetup.start] did not finish.
enum WifiSetupFailure {
  /// The user declined the OS Wi-Fi join prompt.
  declined,

  /// Android likely blocked routing to the camera because a VPN is active.
  vpnSuspected,

  /// The phone could not join the camera's Wi-Fi network (wrong SSID/password,
  /// Wi-Fi off on camera, or timed out).
  joinFailed,

  /// The phone joined the network, but no camera answered `GET /v1/props`.
  unreachable,

  /// The device that answered `GET /v1/props` is not a Ricoh GR II.
  notGr2,

  /// The GR II runs firmware older than 1.10 (research/protocol/gr2.md §8).
  unsupportedFirmware,

  /// [WifiCameraSetup.cancel] stopped the setup.
  cancelled,
}

/// Failure reported by [WifiCameraSetup.start].
final class WifiSetupException implements Exception {
  /// Creates a setup failure with [reason] and optional diagnostic details.
  const new(
    this.reason,
    this.message, {
    this.modelName,
    this.firmwareVersion,
    this.cause,
  });

  /// Machine-readable reason the UI turns into a localized message.
  final WifiSetupFailure reason;

  /// Technical description for logs.
  final String message;

  /// Model name reported by `/v1/props`, when [reason] is
  /// [WifiSetupFailure.notGr2].
  final String? modelName;

  /// Firmware version reported by `/v1/props`, when [reason] is
  /// [WifiSetupFailure.unsupportedFirmware].
  final String? firmwareVersion;

  /// Underlying error, if any.
  final Object? cause;

  @override
  String toString() => 'WifiSetupException(${reason.name}): $message';
}

/// Adds a Wi-Fi-only camera (GR II) by joining its access point with the
/// user-entered [ssid] and [passphrase] and reading `GET /v1/props` to confirm
/// the model, firmware version, and serial number
/// (research/protocol/gr2.md §7).
///
/// On success, the Wi-Fi connection stays active so the app's camera session
/// can take it over without prompting the user again. On failure or [cancel],
/// any Wi-Fi join opened by this run is released.
final class WifiCameraSetup {
  /// Creates one setup attempt for [ssid] and [passphrase] on the given camera
  /// environment.
  new(
    this._camera, {
    required String ssid,
    required this.passphrase,
    this.joinTimeout = const Duration(seconds: 45),
    this.verifyTimeout = const Duration(seconds: 12),
    this.probeTimeout = const Duration(seconds: 3),
    this.probeDelay = const Duration(milliseconds: 500),
  }) : ssid = ssid.trim();

  /// Minimum GR II firmware supported (GR WORLD registers 1.10+,
  /// research/protocol/gr2.md §8 item 6).
  static const minimumFirmware = 1.10;

  final GrCameraEnvironment _camera;

  /// Trimmed Wi-Fi network name entered by the user.
  final String ssid;

  /// Wi-Fi passphrase entered by the user.
  final String passphrase;

  /// How long to wait for the OS to join the camera's access point.
  final Duration joinTimeout;

  /// How long to probe `GET /v1/props` after joining.
  final Duration verifyTimeout;

  /// Per-probe timeout for `GET /v1/props`.
  final Duration probeTimeout;

  /// Delay between `GET /v1/props` retries while the camera's web server
  /// finishes coming up.
  final Duration probeDelay;

  bool _started = false;
  bool _cancelled = false;
  GrHttpClient? _http;

  /// Whether [cancel] was called.
  bool get cancelled => _cancelled;

  /// Joins the camera's Wi-Fi, verifies `/v1/props`, and returns the
  /// [GrPairedCamera] record to persist. Throws [WifiSetupException] on
  /// failure or cancellation.
  Future<GrPairedCamera> start({
    void Function(WifiSetupStage stage)? onStage,
  }) async {
    if (_started) throw StateError('WifiCameraSetup.start called twice');
    _started = true;
    if (ssid.isEmpty || passphrase.isEmpty) {
      throw const WifiSetupException(
        WifiSetupFailure.joinFailed,
        'SSID and passphrase are required',
      );
    }

    _camera.event('wifiSetup.start', {'ssid': ssid});
    var joined = false;
    try {
      onStage?.call(WifiSetupStage.joining);
      joined = true;
      try {
        await _camera.wifi.join(
          ssid: ssid,
          passphrase: passphrase,
          security: WifiSecurity.wpa2,
          timeout: joinTimeout,
        );
      } on WifiJoinDeclined catch (e) {
        throw WifiSetupException(
          WifiSetupFailure.declined,
          'Wi-Fi join declined',
          cause: e,
        );
      } on WifiJoinVpnSuspected catch (e) {
        throw WifiSetupException(
          WifiSetupFailure.vpnSuspected,
          'VPN suspected of blocking camera Wi-Fi',
          cause: e,
        );
      } on Object catch (e) {
        if (_cancelled) {
          throw const WifiSetupException(
            WifiSetupFailure.cancelled,
            'Wi-Fi setup cancelled',
          );
        }
        throw WifiSetupException(
          WifiSetupFailure.joinFailed,
          'Wi-Fi join failed: $e',
          cause: e,
        );
      }

      if (_cancelled) {
        throw const WifiSetupException(
          WifiSetupFailure.cancelled,
          'Wi-Fi setup cancelled',
        );
      }
      _camera.event('wifiSetup.joined', {'ssid': ssid});

      onStage?.call(WifiSetupStage.verifying);
      final props = await _verifyProps();
      if (_cancelled) {
        throw const WifiSetupException(
          WifiSetupFailure.cancelled,
          'Wi-Fi setup cancelled',
        );
      }

      final modelString = props.model;
      final model = modelString == null
          ? null
          : GrModel.fromModelString(modelString);
      if (model != GrModel.gr2) {
        throw WifiSetupException(
          WifiSetupFailure.notGr2,
          'expected GR II, got "$modelString"',
          modelName: modelString,
        );
      }

      final firmware = props.firmwareVersion;
      final version = firmware == null
          ? null
          : double.tryParse(firmware.replaceAll('\u0000', '').trim());
      if (version != null && version < minimumFirmware) {
        throw WifiSetupException(
          WifiSetupFailure.unsupportedFirmware,
          'GR II firmware $firmware is older than $minimumFirmware',
          firmwareVersion: firmware,
        );
      }

      final serial = (props.serialNo ?? '').trim();
      final record = GrPairedCamera(
        deviceId: '',
        serialNumber: serial.isNotEmpty ? serial : ssid,
        modelName: modelString ?? GrModel.gr2.modelString,
        firmwareRevision: firmware,
        wifiSsid: ssid,
        wifiPassphrase: passphrase,
      );
      _camera.event('wifiSetup.done', {
        'model': record.modelName,
        'serial': record.serialNumber,
        'firmware': record.firmwareRevision,
        'ssid': ssid,
      });
      return record;
    } on Object catch (e) {
      _camera.event('wifiSetup.failed', {
        'ssid': ssid,
        'error': '$e',
        'cancelled': _cancelled,
      });
      if (joined) {
        try {
          await _camera.wifi.leave();
        } on Object {
          // Best-effort release on failure.
        }
      }
      if (e is WifiSetupException) rethrow;
      throw WifiSetupException(
        _cancelled ? WifiSetupFailure.cancelled : WifiSetupFailure.unreachable,
        '$e',
        cause: e,
      );
    } finally {
      _http?.close(force: true);
      _http = null;
    }
  }

  /// Stops the setup run and releases any Wi-Fi join in progress.
  Future<void> cancel() async {
    if (_cancelled) return;
    _cancelled = true;
    _http?.close(force: true);
    try {
      await _camera.wifi.leave();
    } on Object {
      // Best-effort cancellation.
    }
  }

  Future<GrProps> _verifyProps() async {
    final factory = _camera.httpFactory;
    final http =
        (factory != null
              ? factory(_camera.cameraHost, _camera.trace)
              : GrHttpClient(_camera.cameraHost, trace: _camera.trace))
          ..closeConnections = true;
    _http = http;

    final deadline = DateTime.now().add(verifyTimeout);
    Object? lastError;
    var probes = 0;
    while (!_cancelled) {
      probes++;
      try {
        final props = await http.props().timeout(probeTimeout);
        _camera.event('wifiSetup.props', {
          'probes': probes,
          'model': props.model,
          'firmware': props.firmwareVersion,
          'serial': props.serialNo,
        });
        return props;
      } on Object catch (e) {
        lastError = e;
        if (_cancelled) {
          throw const WifiSetupException(
            WifiSetupFailure.cancelled,
            'Wi-Fi setup cancelled',
          );
        }
        final remaining = deadline.difference(DateTime.now());
        if (remaining <= Duration.zero) break;
        await Future<void>.delayed(
          remaining < probeDelay ? remaining : probeDelay,
        );
      }
    }
    throw WifiSetupException(
      _cancelled ? WifiSetupFailure.cancelled : WifiSetupFailure.unreachable,
      'camera did not answer /v1/props after $probes probes: $lastError',
      cause: lastError,
    );
  }
}
