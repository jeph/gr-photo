import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/shared/window/desktop_layout.dart';
import 'package:grphoto/src/shoot/domain/live_view_controller.dart';
import 'package:grphoto/src/shoot/domain/shoot_drive.dart';
import 'package:grphoto/src/shoot/domain/shoot_model.dart';

extension ShootTimerLabel on ShootTimer {
  /// `Off`, `2 s`, `10 s`.
  String label(AppLocalizations l10n) => switch (delay) {
    null => l10n.shootTimerOff,
    final delay => l10n.shootTimerSeconds(delay.inSeconds),
  };
}

extension ShootDriveLabel on ShootDrive {
  /// The name the camera's Drive menu uses.
  String label(AppLocalizations l10n) => switch (this) {
    ShootDrive.single => l10n.shootDriveSingle,
    ShootDrive.continuous => l10n.shootDriveContinuous,
    ShootDrive.bracket => l10n.shootDriveBracket,
    ShootDrive.multipleExposure => l10n.shootDriveMultipleExposure,
    ShootDrive.interval => l10n.shootDriveInterval,
    ShootDrive.intervalComposite => l10n.shootDriveIntervalComposite,
  };
}

/// The camera's drive, or its raw value for one outside the GR III/IV table.
String driveName(AppLocalizations l10n, ShootModel model) =>
    model.driveAndTimer?.$1.label(l10n) ??
    (model.drive == null ? '—' : '${model.drive}');

/// Mode dial label: `Av`, `U1`, `SFP` as the camera's dial reads; the modes
/// named by a word (Auto, Movie, Astro) are messages.
String exposureLabel(AppLocalizations l10n, BleShootingMode mode) {
  final user = mode.userMode.known;
  if (user != null && user != BleUserMode.none) {
    return user.name.toUpperCase();
  }
  final known = mode.mode.known;
  if (known == null) return '${mode.mode.raw}';
  return switch (known) {
    BleExposureMode.p => 'P',
    BleExposureMode.av => 'Av',
    BleExposureMode.tv => 'Tv',
    BleExposureMode.m => 'M',
    BleExposureMode.b => 'B',
    BleExposureMode.bt => 'BT',
    BleExposureMode.t => 'T',
    BleExposureMode.auto => l10n.shootExposureAuto,
    BleExposureMode.tav => 'TAv',
    BleExposureMode.sv => 'Sv',
    BleExposureMode.x => 'X',
    BleExposureMode.movieP ||
    BleExposureMode.movieTv ||
    BleExposureMode.movieAv ||
    BleExposureMode.movieTav ||
    BleExposureMode.movieM => l10n.shootExposureMovie,
    BleExposureMode.astroTracer ||
    BleExposureMode.astroTracerT ||
    BleExposureMode.astroTracerBt ||
    BleExposureMode.astroTracerType3 => l10n.shootExposureAstro,
    BleExposureMode.sfp => 'SFP',
  };
}

/// Mode dial label from `/v1/props` `exposureMode` for Wi-Fi-only cameras
/// (GR II firmware 3.00, research/protocol/gr2-http-api.md §5.1).
String httpExposureLabel(AppLocalizations l10n, String mode) => switch (mode) {
  'P' => 'P',
  'AV' => 'Av',
  'TV' => 'Tv',
  'TAV' => 'TAv',
  'M' => 'M',
  'auto' => l10n.shootExposureAuto,
  'movie' => l10n.shootExposureMovie,
  _ => mode,
};

/// The name of the `/v1/props` setting [key].
String settingName(AppLocalizations l10n, String key) => switch (key) {
  'av' => l10n.liveViewAperture,
  'tv' => l10n.liveViewShutter,
  'sv' => l10n.liveViewIso,
  'xv' => l10n.liveViewEv,
  'meteringMode' => l10n.liveViewMetering,
  'effect' => l10n.liveViewImageControl,
  'WBMode' => l10n.liveViewWhiteBalance,
  _ => key,
};

/// A `/v1/props` setting value as the camera shows it
/// (remote-shooting.md §4.3; the Image Controls of the GR IV family,
/// whose names the GR IV 1.20 firmware lists for every body,
/// image-control.md §3): readouts such as `f/2.8`, `1/250` and `AUTO` as
/// data, menu names such as Spot and Positive Film as messages.
String settingLabel(AppLocalizations l10n, String key, String value) =>
    switch (key) {
      'av' => value == '---' || value.isEmpty ? '---' : 'f/$value',
      'tv' => _shutterLabel(value),
      'sv' => switch (value) {
        'auto' => 'AUTO',
        'auto_hi' => 'AUTO-HI',
        'off' || '' => '---',
        _ => value,
      },
      'xv' => _evLabel(value),
      'meteringMode' => switch (value) {
        'multi' => l10n.shootMeteringMulti,
        'center' => l10n.shootMeteringCenter,
        'spot' => l10n.shootMeteringSpot,
        'highlight' => l10n.shootMeteringHighlight,
        _ => value,
      },
      'effect' => switch (value) {
        'off' => l10n.shootEffectStandard,
        'col_vivid' => l10n.shootEffectVivid,
        'col_bright' => l10n.shootEffectBright,
        'efc_monochrome' => l10n.shootEffectMonotone,
        'efc_monoToning' => l10n.shootEffectBwToning,
        'efc_softMonochrome' => l10n.shootEffectSoftMonotone,
        'efc_hardMonochrome' => l10n.shootEffectHardMonotone,
        'efc_highContrast' => l10n.shootEffectHiContrast,
        'efc_negaFilm' => l10n.looksBaseNegativeFilm,
        'efc_posiFilm' || 'efc_positiveFilm' => l10n.shootEffectPositiveFilm,
        'efc_cineYellow' => l10n.looksBaseCinemaYellow,
        'efc_cineGreen' => l10n.looksBaseCinemaGreen,
        'efc_crossProcess' => l10n.looksBaseCrossProcessing,
        'efc_bleachBypass' => l10n.shootEffectBleachBypass,
        'efc_retro' => l10n.shootEffectRetro,
        'efc_miniature' || 'efc_miniaturize' => l10n.shootEffectMiniaturize,
        'efc_shiftCrop' => l10n.shootEffectShiftCrop,
        'efc_highKey' => l10n.shootEffectHighKey,
        'efc_HDRTone' || 'efc_hdrTone' => l10n.shootEffectHdrTone,
        'efc_clarity' => l10n.shootEffectClarity,
        'efc_shiny' || 'efc_brilliance' => l10n.shootEffectBrilliance,
        'efc_slight' => l10n.shootEffectSlight,
        'efc_vibrant' => l10n.shootEffectVibrant,
        'efc_portrait' => l10n.shootEffectPortrait,
        'efc_monoStandard' => l10n.looksBaseMonoStandard,
        'efc_monoSoft' => l10n.looksBaseMonoSoft,
        'efc_monoHighContrast' => l10n.looksBaseMonoHighContrast,
        'efc_monoGrainy' => l10n.looksBaseGrainy,
        'efc_monoSolid' => l10n.looksBaseSolid,
        'efc_monoHDRTone' => l10n.looksBaseMonoHdrTone,
        // The firmware's spelling.
        'efc_pallete' => l10n.looksBasePalette,
        'efc_solarization' => l10n.looksBaseSolarized,
        'efc_pictorialism' => l10n.looksBasePictorialist,
        'col_custom1' => l10n.shootEffectCustom1,
        'col_custom2' => l10n.shootEffectCustom2,
        'col_custom3' => l10n.shootEffectCustom3,
        _ => value,
      },
      'WBMode' => switch (value) {
        'auto' => l10n.shootWbAuto,
        'multiAuto' => l10n.shootWbMultiAuto,
        'daylight' => l10n.shootWbDaylight,
        'shade' => l10n.shootWbShade,
        'cloud' => l10n.shootWbCloudy,
        'tungsten' => l10n.shootWbIncandescent1,
        'warmWhiteFluorescent' => l10n.shootWbFluorescentWarm,
        'daylightFluorescent' => l10n.shootWbFluorescentDaylight,
        'dayWhiteFluorescent' => l10n.shootWbFluorescentNeutral,
        'coolWhiteFluorescent' => l10n.shootWbFluorescentCool,
        'incandescent' => l10n.shootWbIncandescent2,
        'manual1' => l10n.shootWbManual,
        'cte' => l10n.shootWbCte,
        'custom' => l10n.shootWbColorTemp,
        _ => value,
      },
      _ => value,
    };

/// `N.D` is N/D seconds: `1.320` -> `1/320`, `10.13` -> `1/1.3`,
/// `3.10` -> `0.3"`, `2.1` -> `2"`.
String _shutterLabel(String value) {
  if (value.isEmpty || value == '---') return '---';
  final parts = value.split('.');
  if (parts.length != 2) return value;
  final n = int.tryParse(parts[0]);
  final d = int.tryParse(parts[1]);
  if (n == null || d == null || d == 0) return value;
  if (n == 1 && d > 1) return '1/$d';
  if (n == 10 && d > 10) return '1/${d / 10}';
  final seconds = n / d;
  final text = seconds == seconds.roundToDouble()
      ? '${seconds.round()}'
      : '$seconds';
  return '$text"';
}

String _evLabel(String value) {
  final v = double.tryParse(value);
  if (v == null) return value;
  if (v == 0) return '±0.0';
  return value.startsWith('+') || value.startsWith('-') ? value : '+$value';
}

String settingRefusalMessage(AppLocalizations l10n, SettingRefusal refusal) =>
    switch (refusal) {
      SettingRefusalNotOnWifi() => l10n.liveViewNotOnWifi,
      SettingRefusalByCamera(code: null) => l10n.liveViewSettingFailed,
      SettingRefusalByCamera(code: final code?) =>
        l10n.liveViewSettingFailedCode(code),
    };

String shootRefusalMessage(AppLocalizations l10n, ShootRefusal refusal) =>
    switch ((refusal.request, refusal.code)) {
      (ShootRequest.shutter, null) => l10n.shootShutterFailed,
      (ShootRequest.shutter, final code?) => l10n.shootShutterFailedCode(code),
      (ShootRequest.driveMode, null) => l10n.shootDriveFailed,
      (ShootRequest.driveMode, final code?) => l10n.shootDriveFailedCode(code),
    };

/// Why the camera did not turn on, under "Couldn't turn … on".
String shootPowerFailureMessage(
  AppLocalizations l10n,
  ShootPowerFailure failure,
) => switch (failure) {
  ShootPowerFailure.bluetoothOff => l10n.shootPowerFailureBluetoothOff(
    thisDevice,
  ),
  ShootPowerFailure.needsPairing => l10n.shootPowerFailureNeedsPairing(
    thisDevice,
  ),
  ShootPowerFailure.linkLost => l10n.shootPowerFailureLinkLost,
  ShootPowerFailure.noAnswer => l10n.shootPowerFailureNoAnswer,
};
