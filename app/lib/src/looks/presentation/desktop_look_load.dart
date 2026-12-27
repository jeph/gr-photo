import 'dart:async';

import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/cameras/presentation/camera_drawing.dart';
import 'package:grphoto/src/connection/domain/connect_failure.dart';
import 'package:grphoto/src/connection/domain/connection_controller.dart';
import 'package:grphoto/src/connection/domain/connection_status.dart';
import 'package:grphoto/src/connection/presentation/connect_failure_view.dart';
import 'package:grphoto/src/looks/domain/looks_model.dart';
import 'package:grphoto/src/looks/domain/saved_look.dart';
import 'package:grphoto/src/looks/presentation/look_slots.dart';
import 'package:grphoto/src/looks/presentation/look_widgets.dart';
import 'package:grphoto/src/navigation/domain/desktop_navigation.dart';
import 'package:grphoto/src/shared/scope.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/desktop_button.dart';
import 'package:grphoto/src/shared/widgets/desktop_card.dart';
import 'package:grphoto/src/shared/widgets/desktop_menu.dart';
import 'package:grphoto/src/shared/widgets/desktop_pressable.dart';
import 'package:grphoto/src/shared/widgets/desktop_sheet.dart';
import 'package:material_ui/material_ui.dart';

/// The commands that load [look] under [name] into a Custom slot of [model]'s
/// camera: one for each slot, or while the slots are not read a single one
/// that connects first ([loadLookByAsking]).
List<DesktopMenuAction> loadLookActions(
  BuildContext context,
  LooksModel model, {
  required String name,
  required Look look,
}) {
  final l10n = context.l10n;
  if (model.slots == null) {
    return [
      DesktopMenuAction(
        key: const Key('look-load-ask'),
        label: l10n.looksLoadIntoMenu,
        onSelected: canLoadByAsking(model, look)
            ? () => unawaited(
                loadLookByAsking(context, model, name: name, look: look),
              )
            : null,
      ),
    ];
  }
  return [
    for (var n = 1; n <= 3; n++)
      DesktopMenuAction(
        key: Key('look-load-$n'),
        label: l10n.looksLoadInto(n),
        onSelected: model.canLoad(look)
            ? () => unawaited(
                confirmAndLoad(
                  context,
                  model,
                  name: name,
                  look: look,
                  number: n,
                ),
              )
            : null,
      ),
  ];
}

/// Whether [look] could be loaded once [model]'s camera is connected.
bool canLoadByAsking(LooksModel model, Look look) =>
    model.onCamera &&
    model.slots == null &&
    model.state != SlotsState.needsFirmware &&
    look.offeredBy(model.body);

/// Connects [model]'s camera, at once ([connect]) or when the user says so,
/// asks which Custom slot is meant and loads [look] into it. [context] has to
/// outlive the connecting, which changes what the page shows.
Future<void> loadLookByAsking(
  BuildContext context,
  LooksModel model, {
  required String name,
  required Look look,
  bool connect = false,
}) async {
  final navigation = Provided.of<DesktopNavigation>(context);
  if (connect) navigation.connect();
  final number = await showDesktopSheet<int>(
    context,
    builder: (_) => _LoadSheet(model: model, name: name),
  );
  if (number == null) {
    if (model.connection?.status == ConnectionStatus.connecting) {
      navigation.disconnect();
    }
    return;
  }
  if (!context.mounted) return;
  await confirmAndLoad(context, model, name: name, look: look, number: number);
}

/// Answers with the slot (1–3) chosen.
class _LoadSheet extends StatelessWidget {
  const new({required this.model, required this.name});

  final LooksModel model;
  final String name;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final connection = Provided.of<ConnectionController>(context);
    final navigation = Provided.of<DesktopNavigation>(context);
    final cancel = DesktopButton(
      label: l10n.commonCancel,
      onPressed: () => Navigator.pop(context),
    );
    return ListenableBuilder(
      listenable: Listenable.merge([model, connection, navigation]),
      builder: (context, _) {
        final title = l10n.looksDesktopLoadTitle(name);
        if (model.slots != null) {
          return DesktopSheet(
            title: title,
            message: l10n.looksDesktopLoadChoose,
            actions: [cancel],
            children: [
              Row(
                spacing: 12,
                children: [
                  for (var n = 1; n <= 3; n++)
                    Expanded(child: _slot(context, n)),
                ],
              ),
            ],
          );
        }
        if (model.slotsUnavailable) {
          return DesktopSheet(
            title: title,
            message: slotsUnavailableText(l10n, model),
            actions: [
              cancel,
              if (model.state == SlotsState.failed)
                DesktopButton.primary(
                  label: l10n.looksTryAgain,
                  onPressed: model.retry,
                ),
            ],
          );
        }
        if (_isConnecting(model, connection, navigation)) {
          return DesktopSheet(
            title: title,
            actions: [cancel],
            children: const [
              Padding(padding: EdgeInsets.all(12), child: _Connecting()),
            ],
          );
        }
        if (_failureOf(connection, navigation) case final failure?) {
          return DesktopSheet(
            title: title,
            actions: [cancel],
            children: [
              ConnectFailureView(
                camera: connection.camera!,
                failure: failure,
                connection: connection,
              ),
            ],
          );
        }
        return DesktopSheet(
          title: title,
          message: l10n.looksDesktopLoadConnect(connection.camera?.name ?? ''),
          actions: [
            cancel,
            DesktopButton.primary(
              key: const Key('look-load-connect'),
              label: l10n.camerasConnect,
              onPressed: navigation.connect,
            ),
          ],
        );
      },
    );
  }

  Widget _slot(BuildContext context, int number) {
    final c = GrColors.of(context);
    final slot = model.slots?[number - 1];
    return DesktopPressable(
      key: Key('look-load-slot-$number'),
      radius: GrRadii.md,
      onPressed: () => Navigator.pop(context, number),
      builder: (context, press) => Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: press.hovered ? c.s3 : c.s2,
          borderRadius: BorderRadius.circular(GrRadii.md),
          border: Border.all(color: press.hovered ? c.accent : c.line2),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(
              aspectRatio: 3 / 2,
              child: LookSlotPicture(model: model, number: number, slot: slot),
            ),
            Padding(
              padding: const EdgeInsets.all(10),
              child: LookSlotCaption(slot: slot, withAdjustments: false),
            ),
          ],
        ),
      ),
    );
  }
}

bool _isConnecting(
  LooksModel model,
  ConnectionController connection,
  DesktopNavigation navigation,
) =>
    connection.status == ConnectionStatus.connecting ||
    model.state == SlotsState.reading ||
    (navigation.cameraAsked && !connection.needsConnect(wifi: false));

/// Why the connection failed that the user asked for on this page.
ConnectFailure? _failureOf(
  ConnectionController connection,
  DesktopNavigation navigation,
) =>
    navigation.cameraAsked &&
        connection.camera != null &&
        connection.needsConnect(wifi: false)
    ? connection.failure
    : null;

class _Connecting extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) => Row(
    spacing: 12,
    children: [
      const SizedBox.square(
        dimension: 16,
        child: CircularProgressIndicator(strokeWidth: 2),
      ),
      Flexible(
        child: Text(
          context.l10n.connectionPillConnecting,
          style: TextStyle(color: GrColors.of(context).t2),
        ),
      ),
    ],
  );
}

/// Above the saved looks in place of the camera's Custom slots, while those
/// are not read: whose they are, and the way to them.
class DesktopLooksCameraBar extends StatelessWidget {
  const new({
    required this.model,
    required this.connection,
    required this.onDrop,
    super.key,
  });

  /// The page rebuilds this with both.
  final LooksModel model;
  final ConnectionController connection;

  /// A look that can be loaded once the camera is connected was dropped here.
  final void Function(String name, Look look) onDrop;

  @override
  Widget build(BuildContext context) {
    final navigation = Provided.of<DesktopNavigation>(context);
    if (_failureOf(connection, navigation) case final failure?) {
      return DesktopCard(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 2, 16, 16),
            child: ConnectFailureView(
              camera: connection.camera!,
              failure: failure,
              connection: connection,
            ),
          ),
        ],
      );
    }
    final connecting = _isConnecting(model, connection, navigation);
    return DragTarget<SavedLook>(
      onWillAcceptWithDetails: (drag) {
        final look = drag.data.look;
        return !connecting && look != null && canLoadByAsking(model, look);
      },
      onAcceptWithDetails: (drag) {
        final look = drag.data.look;
        if (look != null) onDrop(drag.data.name, look);
      },
      builder: (context, dragged, _) => _bar(
        context,
        navigation,
        connecting: connecting,
        draggedOver: dragged.isNotEmpty,
      ),
    );
  }

  Widget _bar(
    BuildContext context,
    DesktopNavigation navigation, {
    required bool connecting,
    required bool draggedOver,
  }) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    final camera = connection.camera;
    return Container(
      key: const Key('looks-camera'),
      padding: const EdgeInsetsDirectional.fromSTEB(14, 11, 14, 11),
      decoration: BoxDecoration(
        color: draggedOver ? c.accentSoft : c.s1,
        borderRadius: BorderRadius.circular(GrRadii.md),
        border: Border.all(color: draggedOver ? c.accent : c.line),
      ),
      child: Row(
        spacing: 14,
        children: [
          if (camera != null)
            SizedBox(
              width: 52,
              child: ExcludeSemantics(
                child: CameraDrawing(body: camera.body, strokeWidth: 1.1),
              ),
            ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 2,
              children: [
                Text(
                  camera?.name ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                if (connecting)
                  const _Connecting()
                else
                  Text(
                    l10n.looksDesktopConnectHint,
                    style: TextStyle(fontSize: 12.5, color: c.t2),
                  ),
              ],
            ),
          ),
          if (!connecting)
            DesktopButton(
              key: const Key('looks-connect'),
              label: l10n.camerasConnect,
              onPressed: navigation.connect,
            )
          else if (connection.status == ConnectionStatus.connecting)
            DesktopButton(
              label: l10n.commonCancel,
              onPressed: navigation.disconnect,
            ),
        ],
      ),
    );
  }
}
