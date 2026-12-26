import 'dart:async';

import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/cameras/domain/camera_store.dart';
import 'package:grphoto/src/cameras/domain/forget_camera.dart';
import 'package:grphoto/src/cameras/domain/saved_camera.dart';
import 'package:grphoto/src/cameras/presentation/camera_drawing.dart';
import 'package:grphoto/src/cameras/presentation/camera_edit_wifi.dart';
import 'package:grphoto/src/cameras/presentation/camera_identity.dart';
import 'package:grphoto/src/cameras/presentation/camera_rename.dart';
import 'package:grphoto/src/geotag/domain/geotag_controller.dart';
import 'package:grphoto/src/geotag/presentation/geotag_section.dart';
import 'package:grphoto/src/shared/format/format.dart';
import 'package:grphoto/src/shared/scope.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/gr_dialog.dart';
import 'package:grphoto/src/shared/widgets/gr_icon_button.dart';
import 'package:grphoto/src/shared/widgets/group.dart';
import 'package:grphoto/src/shared/widgets/trailing_fit.dart';
import 'package:material_ui/material_ui.dart';

/// One paired camera, from ⋯ on the Cameras screen (mock
/// `b-camera-detail`): rename it, its clock, its background geotagging
/// ([GeotagSection]), or forget it.
/// Connecting is on the Cameras screen: the camera card and its sheet, or
/// the camera's row.
class CameraDetailsScreen extends StatelessWidget {
  const new({required this.serial, super.key});

  final String serial;

  static Future<void> push(BuildContext context, String serial) =>
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => CameraDetailsScreen(serial: serial),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final cameras = Provided.of<CameraStore>(context);
    return Scaffold(
      body: SafeArea(
        child: ListenableBuilder(
          listenable: cameras,
          builder: (context, _) {
            final camera = cameras.cameras
                .where((c) => c.serial == serial)
                .firstOrNull;
            // Forgotten: the screen is closing.
            if (camera == null) return const SizedBox.shrink();
            return ListView(
              key: const Key('camera-details'),
              padding: const EdgeInsets.only(bottom: 32),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 6, 18, 0),
                  child: Row(
                    children: [
                      GrIconButton(
                        key: const Key('camera-details-back'),
                        icon: Icons.arrow_back_rounded,
                        tooltip: context.l10n.camerasBack,
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                ),
                _Header(camera: camera),
                SectionLabel(context.l10n.camerasDetailsSectionThisCamera),
                GroupBox(
                  children: [
                    GroupRow(
                      key: const Key('camera-details-rename'),
                      icon: Icons.edit_outlined,
                      title: context.l10n.camerasDetailsName,
                      trailing: TrailingFit.value(context, camera.name),
                      chevron: true,
                      onTap: () => showRenameCameraDialog(context, camera),
                    ),
                    if (camera.isWifiOnly)
                      GroupRow(
                        key: const Key('camera-details-wifi'),
                        icon: Icons.wifi_rounded,
                        title: context.l10n.camerasDetailsCameraWifi,
                        trailing: TrailingFit.value(
                          context,
                          camera.wifiSsid ?? '',
                        ),
                        chevron: true,
                        onTap: () =>
                            unawaited(showEditWifiDialog(context, camera)),
                      ),
                    _SyncClockRow(camera: camera),
                    GroupRow(
                      icon: Icons.event_outlined,
                      title: camera.isWifiOnly
                          ? context.l10n.camerasDetailsAdded
                          : context.l10n.camerasDetailsPaired,
                      trailing: TrailingFit.value(
                        context,
                        formatDate(context, camera.pairedAt),
                      ),
                    ),
                  ],
                ),
                GeotagSection(camera: camera),
                const SizedBox(height: 22),
                GroupBox(children: [_ForgetRow(camera: camera)]),
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 10, 24, 0),
                  child: Text(
                    camera.isWifiOnly
                        ? context.l10n.camerasDetailsForgetWifiOnlyHint(
                            camera.name,
                          )
                        : context.l10n.camerasDetailsUnpairHint,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.45,
                      color: GrColors.of(context).t3,
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const new({required this.camera});

  final SavedCamera camera;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
      child: Row(
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: c.s3,
              borderRadius: BorderRadius.circular(18),
            ),
            alignment: Alignment.center,
            child: camera.isWifiOnly
                ? SizedBox(
                    width: 46,
                    child: ExcludeSemantics(
                      child: CameraDrawing(body: camera.body, strokeWidth: 1.1),
                    ),
                  )
                : Icon(Icons.photo_camera_outlined, size: 28, color: c.t1),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      camera.name,
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -.2,
                        color: c.t1,
                      ),
                    ),
                    if (camera.isExperimental) const ExperimentalBadge(),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  camera.identityLine(context.l10n),
                  style: GrFonts.monoStyle(context),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Sync camera clock: on unless the user turns it off. Background
/// geotagging, which matches a photo by the time the camera wrote into
/// it, holds it on ([SavedCamera.keepsClock]) with the switch disabled.
/// Its line says what it does, whatever its state.
class _SyncClockRow extends StatelessWidget {
  const new({required this.camera});

  final SavedCamera camera;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final geotag = Provided.of<GeotagController>(context);
    final on = camera.keepsClock;
    final locked = camera.backgroundGeotagging;
    void set({required bool on}) =>
        unawaited(geotag.setSyncClock(camera.serial, on: on));
    return GroupRow(
      key: const Key('camera-details-clock'),
      icon: Icons.schedule_rounded,
      title: l10n.geotagSyncClock,
      subtitle: camera.isWifiOnly
          ? l10n.geotagSyncClockWifiSubtitle
          : l10n.geotagSyncClockSubtitle,
      trailing: Switch(
        key: const Key('camera-details-clock-switch'),
        value: on,
        onChanged: locked ? null : (on) => set(on: on),
      ),
      onTap: locked ? null : () => set(on: !on),
    );
  }
}

class _ForgetRow extends StatelessWidget {
  const new({required this.camera});

  final SavedCamera camera;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    return InkWell(
      key: const Key('camera-forget'),
      onTap: () => _forget(context),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 56),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: c.danger.withValues(alpha: .14),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(
                  Icons.delete_outline_rounded,
                  size: 18,
                  color: c.danger,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  context.l10n.camerasDetailsForget,
                  style: TextStyle(fontSize: 15, color: c.danger),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _forget(BuildContext context) async {
    final forgetCamera = Provided.of<ForgetCamera>(context);
    final navigator = Navigator.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => GrDialog(
        title: context.l10n.camerasDetailsForgetTitle(camera.name),
        message: context.l10n.camerasDetailsForgetMessage,
        actions: [
          GrDialogAction(
            label: context.l10n.camerasDetailsForgetCancel,
            onPressed: () => Navigator.of(context).pop(false),
          ),
          GrDialogAction.destructive(
            key: const Key('camera-forget-confirm'),
            label: context.l10n.camerasDetailsForgetConfirm,
            onPressed: () => Navigator.of(context).pop(true),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    navigator.pop();
    await forgetCamera(camera.serial);
  }
}
