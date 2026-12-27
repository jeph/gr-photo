import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/cameras/domain/camera_presence.dart';
import 'package:grphoto/src/cameras/domain/saved_camera.dart';
import 'package:grphoto/src/connection/domain/connection_controller.dart';
import 'package:grphoto/src/connection/domain/connection_status.dart';
import 'package:grphoto/src/shared/widgets/toast.dart';
import 'package:material_ui/material_ui.dart';

/// Whether the current camera is on: from its session while there is one,
/// else from its advertisement ([seen]); null when neither says.
bool? currentCameraOn(ConnectionController connection, Presence seen) =>
    switch (connection.status) {
      ConnectionStatus.bluetooth ||
      ConnectionStatus.connected => !connection.cameraOff,
      ConnectionStatus.offline ||
      ConnectionStatus.connecting ||
      ConnectionStatus.failed => seen.on,
    };

/// Turns the current camera, [camera], on or off, and says so when it did
/// not take it.
Future<void> switchCameraPower(
  BuildContext context, {
  required SavedCamera camera,
  required ConnectionController connection,
  required bool turnOff,
}) async {
  final toasts = Toasts.of(context);
  final l10n = context.l10n;
  final done = turnOff
      ? await connection.powerOff()
      : await connection.powerOn();
  // A link that could not be made is said where the link is shown, and one
  // that was cancelled needs no word.
  final linked = switch (connection.status) {
    ConnectionStatus.bluetooth || ConnectionStatus.connected => true,
    _ => false,
  };
  if (done || !linked) return;
  toasts.failed(
    turnOff
        ? l10n.camerasPowerOffFailed(camera.name)
        : l10n.camerasPowerOnFailed(camera.name),
  );
}
