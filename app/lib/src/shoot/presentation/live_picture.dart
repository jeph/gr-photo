import 'dart:async';

import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/connection/domain/connection_status.dart';
import 'package:grphoto/src/connection/presentation/connect_failure_view.dart';
import 'package:grphoto/src/connection/presentation/connect_steps.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shoot/domain/live_view_controller.dart';
import 'package:grphoto/src/shoot/domain/shoot_model.dart';
import 'package:grphoto/src/shoot/presentation/shoot_widgets.dart';
import 'package:material_ui/material_ui.dart';

/// The theme round a [LivePicture], always dark: the chosen one when that is
/// dark, and otherwise the Dark theme.
ThemeData viewfinderTheme(BuildContext context) {
  final chosen = GrColors.of(context);
  return grTheme(chosen.brightness == Brightness.dark ? chosen : GrColors.dark);
}

/// The picture, turned upright as the camera is held, with the focus mark;
/// or, until frames come, the steps of joining the camera's Wi-Fi or why it
/// failed.
class LivePicture extends StatelessWidget {
  const new({required this.model, super.key, this.stepsWidth});

  final ShootModel model;

  /// How much of the picture's room, from its start, what shows until
  /// frames come keeps to; null for all of it.
  final double? stepsWidth;

  @override
  Widget build(BuildContext context) {
    final live = model.liveView;
    if (live.phase != LiveViewPhase.streaming) {
      return _BeforePicture(model: model, stepsWidth: stepsWidth);
    }
    final turns = live.orientation?.quarterTurns ?? 0;
    return ValueListenableBuilder<LiveViewFrame?>(
      valueListenable: live.frame,
      builder: (context, frame, _) {
        if (frame == null) return const SizedBox.shrink();
        final d = frame.dimensions;
        final aspect = d == null || d.width == 0 || d.height == 0
            ? 3 / 2
            : d.width / d.height;
        return Center(
          child: AspectRatio(
            aspectRatio: turns.isOdd ? 1 / aspect : aspect,
            // Turned as a whole: taps and the focus mark stay in the
            // frame's own layout, which is how the camera takes a focus
            // point (remote-shooting.md §3.2).
            child: RotatedBox(
              key: Key('live-turned-$turns'),
              quarterTurns: turns,
              child: LayoutBuilder(
                builder: (context, box) => GestureDetector(
                  key: const Key('live-picture'),
                  onTapUp: live.canFocus
                      ? (t) => unawaited(
                          live.cameraLiveView?.focusAt(
                            Offset(
                              t.localPosition.dx / box.maxWidth,
                              t.localPosition.dy / box.maxHeight,
                            ),
                          ),
                        )
                      : null,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Image.memory(
                        frame.jpeg,
                        gaplessPlayback: true,
                        fit: BoxFit.fill,
                      ),
                      if (live.focus case final f?)
                        _FocusMark(mark: f, size: box.biggest),
                      if (live.focusLocked)
                        Positioned(
                          left: 12,
                          top: 12,
                          child: _FocusLock(live: live),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Until frames come: the steps of joining the camera's Wi-Fi, or why there is
/// no picture.
class _BeforePicture extends StatelessWidget {
  const new({required this.model, required this.stepsWidth});

  final ShootModel model;

  /// See [LivePicture.stepsWidth].
  final double? stepsWidth;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final live = model.liveView;
    final connection = live.connection;
    final failure = connection.failure;
    final camera = connection.camera;
    final phase = live.phase;
    final Widget content;
    // Another page asked for the join, before live view could turn the camera
    // on.
    final joining =
        phase == LiveViewPhase.joining ||
        (connection.status == ConnectionStatus.connecting &&
            connection.step == ConnectStep.wifi);
    if (phase == LiveViewPhase.off && !joining) {
      // Turning the camera on first, or it is off.
      content = ShootPowerLine(model: model);
    } else if (phase == LiveViewPhase.joining &&
        failure != null &&
        failure.step == ConnectStep.wifi &&
        camera != null) {
      content = ConnectFailureView(
        camera: camera,
        failure: failure,
        connection: connection,
      );
    } else if (joining) {
      content = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(switch (camera?.name) {
            final name? => context.l10n.liveViewJoining(name),
            null => context.l10n.liveViewJoiningUnnamed,
          }, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          const SizedBox(height: 16),
          ConnectSteps(connection: connection),
        ],
      );
    } else {
      content = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const CircularProgressIndicator(),
          const SizedBox(height: 14),
          Text(context.l10n.liveViewStarting, style: TextStyle(color: c.t2)),
        ],
      );
    }
    final stepsWidth = this.stepsWidth;
    return LayoutBuilder(
      builder: (context, box) => SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: box.maxHeight),
          child: Padding(
            padding: EdgeInsetsDirectional.only(
              end: stepsWidth == null ? 0 : box.maxWidth - stepsWidth,
            ),
            child: Center(
              child: Padding(
                key: Key('live-${phase.name}'),
                padding: const EdgeInsets.symmetric(horizontal: 32),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: content,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Says that focus is locked (GR II); a tap unlocks it.
class _FocusLock extends StatelessWidget {
  const new({required this.live});

  final LiveViewController live;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    return GestureDetector(
      key: const Key('live-af-locked'),
      onTap: () => unawaited(live.unlockFocus()),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: .72),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: c.ok.withValues(alpha: .7)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              context.l10n.liveViewAfLocked,
              style: GrFonts.monoStyle(
                context,
                size: 10.5,
                color: c.ok,
                weight: FontWeight.w600,
              ),
            ),
            const SizedBox(width: 4),
            Icon(Icons.close_rounded, size: 12, color: c.ok),
          ],
        ),
      ),
    );
  }
}

class _FocusMark extends StatelessWidget {
  const new({required this.mark, required this.size});

  final FocusMark mark;
  final Size size;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    const side = 72.0;
    final color = switch (mark.state) {
      FocusState.focusing => c.accent,
      FocusState.focused => c.ok,
      FocusState.missed => c.danger,
    };
    return Positioned(
      key: Key('live-focus-${mark.state.name}'),
      left: mark.at.dx * size.width - side / 2,
      top: mark.at.dy * size.height - side / 2,
      width: side,
      height: side,
      child: IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border.all(color: color, width: 1.5),
            borderRadius: BorderRadius.circular(4),
          ),
        ),
      ),
    );
  }
}
