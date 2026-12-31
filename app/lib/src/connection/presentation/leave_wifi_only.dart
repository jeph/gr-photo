import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/connection/domain/connection_controller.dart';
import 'package:grphoto/src/shared/widgets/gr_dialog.dart';
import 'package:grphoto/src/shared/widgets/toast.dart';
import 'package:grphoto/src/shared/window/desktop_layout.dart';
import 'package:material_ui/material_ui.dart';

/// To be asked before anything ends the session to a camera that has Wi-Fi
/// alone (GR II): nothing but turning the camera off ends its Wi-Fi
/// (research/protocol/gr2-connection.md §3), and a computer would stay on it.
/// Turns the camera off if the user wants that. False when the user stays
/// connected, or the camera could not be turned off.
Future<bool> mayLeaveWifiOnlyCamera(
  BuildContext context,
  ConnectionController connection,
) async {
  final camera = connection.camera;
  if (!usesDesktopLayout ||
      camera == null ||
      !camera.isWifiOnly ||
      !connection.inSession ||
      connection.reconnecting) {
    return true;
  }
  final l10n = context.l10n;
  final toasts = Toasts.of(context);
  final turnOff = await showDialog<bool>(
    context: context,
    builder: (context) => GrDialog(
      key: const Key('leave-wifi-only'),
      title: l10n.connectionDesktopTurnOffTitle(camera.name),
      message: l10n.connectionDesktopTurnOffBody,
      actions: [
        GrDialogAction(
          key: const Key('leave-wifi-only-cancel'),
          label: l10n.camerasCancel,
          onPressed: () => Navigator.pop(context),
        ),
        GrDialogAction(
          key: const Key('leave-wifi-only-leave-on'),
          label: l10n.connectionDesktopLeaveOn,
          onPressed: () => Navigator.pop(context, false),
        ),
        GrDialogAction.answer(
          key: const Key('leave-wifi-only-turn-off'),
          label: l10n.connectionSheetPowerOffAction,
          onPressed: () => Navigator.pop(context, true),
        ),
      ],
    ),
  );
  if (turnOff == null) return false;
  // It may have been turned off at the camera meanwhile.
  if (!turnOff || !connection.inSession || await connection.powerOff()) {
    return true;
  }
  toasts.failed(l10n.camerasPowerOffFailed(camera.name));
  return !connection.inSession;
}
