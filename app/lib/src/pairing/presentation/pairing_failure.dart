import 'package:flutter/foundation.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/shared/window/desktop_layout.dart';

/// What the failure page shows for one failed pairing run.
@immutable
final class PairingFailureInfo {
  const new({
    required this.title,
    required this.body,
    required this.steps,
    required this.detail,
    this.hintTitle,
    this.hintBody,
  });

  /// Maps a `pairCamera` error to messages. The steps follow how the
  /// camera's [body] pairs and where its menu keeps Bluetooth. Anything that
  /// is not a [GrPairingException] (a scan error, Bluetooth turning off)
  /// gets the generic page.
  factory from(
    Object error, {
    required String camera,
    required CameraBody body,
    required AppLocalizations l10n,
  }) {
    final detail = l10n.pairingErrorCode(errorCode(error));
    final passkey = body.supports(CameraFeature.passkeyPairing);
    // The step is the app's own button on a phone and the button of macOS's
    // window on a Mac, which comes after the code typed there.
    final tapsPair = !(passkey && usesDesktopLayout);
    final retrySteps = [
      l10n.pairingStepReopenExecutePairing,
      if (tapsPair) l10n.pairingStepTapPair(thisDevice),
      if (passkey)
        l10n.pairingStepEnterCode(thisDevice)
      else
        l10n.pairingStepPressOk,
    ];
    final removeBondSteps = [
      l10n.pairingStepDeletePhoneFromCamera(thisDevice),
      l10n.pairingStepDeleteCameraFromPhone(thisDevice),
      l10n.pairingStepReopenExecutePairing,
    ];
    if (error is! GrPairingException) {
      return PairingFailureInfo(
        title: l10n.pairingFailedTitle,
        body: l10n.pairingFailedUnexpectedBody,
        steps: retrySteps,
        hintTitle: l10n.pairingPairedBeforeTitle(thisDevice),
        hintBody: l10n.pairingPairedBeforeBody(thisDevice),
        detail: detail,
      );
    }
    switch (error.failure) {
      case GrPairingFailure.notFound:
        return PairingFailureInfo(
          title: l10n.pairingNotFoundTitle(camera),
          body: l10n.pairingNotFoundBody,
          steps: [
            l10n.pairingStepTurnOnAndKeepClose(thisDevice),
            if (body.supports(CameraFeature.bluetoothSettingMenu))
              l10n.pairingStepCheckActionModeBluetoothSetting
            else
              l10n.pairingStepCheckActionMode,
            l10n.pairingStepReopenExecutePairing,
          ],
          detail: detail,
        );
      case GrPairingFailure.cameraOff:
        return PairingFailureInfo(
          title: l10n.pairingCameraOffTitle(camera),
          body: l10n.pairingCameraOffBody,
          steps: [l10n.pairingStepTurnOn, l10n.pairingStepReopenExecutePairing],
          detail: detail,
        );
      case GrPairingFailure.connectFailed:
        return PairingFailureInfo(
          title: l10n.pairingConnectFailedTitle(camera),
          body: l10n.pairingConnectFailedBody,
          steps: [
            l10n.pairingStepKeepClose(thisDevice),
            l10n.pairingStepReopenExecutePairing,
            if (passkey) ...[
              if (tapsPair) l10n.pairingStepTapPair(thisDevice),
              l10n.pairingStepEnterCode(thisDevice),
            ] else
              l10n.pairingStepTapPairThenOk(thisDevice),
          ],
          detail: detail,
        );
      case GrPairingFailure.notConfirmed when _bondRejected(error.cause):
        // Reported when the peer refuses stored keys. Only seen on a Mac
        // so far, so the copy names what to do, not what the phone says.
        return PairingFailureInfo(
          title: l10n.pairingRefusedTitle(camera, thisDevice),
          body: l10n.pairingRefusedBody(thisDevice),
          steps: removeBondSteps,
          detail: detail,
        );
      case GrPairingFailure.notConfirmed:
        return PairingFailureInfo(
          title: l10n.pairingFailedTitle,
          body: l10n.pairingNotConfirmedBody,
          steps: retrySteps,
          hintTitle: l10n.pairingPairedBeforeTitle(thisDevice),
          hintBody: l10n.pairingPairedBeforeBody(thisDevice),
          detail: detail,
        );
      case GrPairingFailure.bondUnusable:
        return PairingFailureInfo(
          title: l10n.pairingBondUnusableTitle(camera),
          body: l10n.pairingBondUnusableBody(thisDevice),
          steps: removeBondSteps,
          detail: detail,
        );
      case GrPairingFailure.registrationFailed:
        return PairingFailureInfo(
          title: l10n.pairingRegistrationFailedTitle(camera),
          body: passkey
              ? l10n.pairingRegistrationFailedBodyPasskey(thisDevice)
              : l10n.pairingRegistrationFailedBody,
          steps: retrySteps,
          hintTitle: l10n.pairingPairedBeforeTitle(thisDevice),
          hintBody: l10n.pairingPairedBeforeBody(thisDevice),
          detail: detail,
        );
    }
  }

  final String title;
  final String body;
  final List<String> steps;
  final String? hintTitle;
  final String? hintBody;

  /// The [errorCode], shown small for support.
  final String detail;

  /// The pairing step that failed and the Bluetooth error category under it,
  /// such as `notConfirmed/bondRejected`. Not translated.
  static String errorCode(Object error) => switch (error) {
    GrPairingException(:final failure, cause: BleException(:final code)) =>
      '${failure.name}/${code.name}',
    GrPairingException(:final failure) => failure.name,
    BleException(:final code) => code.name,
    _ => '${error.runtimeType}',
  };

  static bool _bondRejected(Object? cause) =>
      cause is BleException && cause.code == BleErrorCode.bondRejected;
}

/// What to do about a Bluetooth [error] while looking for cameras.
String bluetoothErrorText(AppLocalizations l10n, Object error) =>
    switch (error) {
      BleException(code: BleErrorCode.poweredOff) =>
        l10n.pairingBluetoothOffBody(thisDevice),
      BleException(code: BleErrorCode.unauthorized) =>
        l10n.pairingBluetoothDeniedBody(thisDevice),
      _ => l10n.pairingErrorCode(PairingFailureInfo.errorCode(error)),
    };
