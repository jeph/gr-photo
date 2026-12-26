import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/cameras/domain/camera_store.dart';
import 'package:grphoto/src/connection/domain/connection_controller.dart';
import 'package:grphoto/src/connection/domain/link_state.dart';
import 'package:grphoto/src/connection/presentation/camera_sheet.dart';
import 'package:grphoto/src/connection/presentation/link_label_text.dart';
import 'package:grphoto/src/shared/scope.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

/// Camera name, link state and battery at the top of the Library (mock
/// `.pill` in `b-library-*`, `b-connect`). Tapping opens the camera sheet.
/// [stacked] puts the state under the name, for a place too narrow for
/// both in a row (live view's rail); it has to bound the pill's width.
class CameraPill extends StatelessWidget {
  const new({super.key, this.stacked = false});

  final bool stacked;

  @override
  Widget build(BuildContext context) {
    final cameras = Provided.of<CameraStore>(context);
    final connection = Provided.of<ConnectionController>(context);
    return ListenableBuilder(
      listenable: Listenable.merge([cameras, connection]),
      builder: (context, _) {
        final camera = cameras.current;
        if (camera == null) return const SizedBox.shrink();
        final c = GrColors.of(context);
        final link = LinkState.of(connection);
        final battery = connection.cameraStatus?.battery;
        return Semantics(
          button: true,
          label: context.l10n.connectionPillSemantics(
            camera.name,
            link.label.text(context.l10n),
          ),
          excludeSemantics: true,
          child: Material(
            key: const Key('camera-pill'),
            color: c.s2,
            shape: StadiumBorder(side: BorderSide(color: c.line)),
            child: InkWell(
              customBorder: const StadiumBorder(),
              onTap: () => showCameraSheet(context),
              // Grows with large text instead of clipping it.
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 34),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(6, 4, 12, 4),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final dot = Container(
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: c.s4,
                        ),
                        child: Icon(
                          Icons.photo_camera_outlined,
                          size: 13,
                          color: c.t1,
                        ),
                      );
                      final name = Text(
                        camera.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: c.t1,
                        ),
                      );
                      final meta = _Meta(
                        link: link,
                        battery: link.label == LinkLabel.wifi ? battery : null,
                      );
                      if (stacked) {
                        return Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            dot,
                            const SizedBox(width: 8),
                            Flexible(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  name,
                                  FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: AlignmentDirectional.centerStart,
                                    child: meta,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        );
                      }
                      // Headers may give the pill unbounded width (a Row
                      // child), where Flexible is not allowed; there the
                      // name gets a fixed cap instead. When bounded, the
                      // state keeps its natural size up to half the pill
                      // (shrinking only beyond that) and the name ellipsizes
                      // into the rest.
                      return Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          dot,
                          const SizedBox(width: 8),
                          if (constraints.hasBoundedWidth) ...[
                            Flexible(child: name),
                            const SizedBox(width: 8),
                            ConstrainedBox(
                              constraints: BoxConstraints(
                                maxWidth: constraints.maxWidth / 2,
                              ),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: meta,
                              ),
                            ),
                          ] else ...[
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 150),
                              child: name,
                            ),
                            const SizedBox(width: 8),
                            meta,
                          ],
                        ],
                      );
                    },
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

class _Meta extends StatelessWidget {
  const new({required this.link, required this.battery});

  final LinkState link;

  /// Percent, on the camera's Wi-Fi when the camera reported it.
  final int? battery;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final color = switch (link.kind) {
      LinkKind.offline => c.t3,
      LinkKind.connecting || LinkKind.reconnecting => c.accent,
      LinkKind.connected => c.t2,
      LinkKind.failed => c.danger,
    };
    final style = GrFonts.monoStyle(context, size: 11.5, color: color);
    final battery = this.battery;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (link.kind == LinkKind.connected) ...[
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: c.ok,
              boxShadow: [
                BoxShadow(color: c.ok.withValues(alpha: .2), spreadRadius: 3),
              ],
            ),
          ),
          const SizedBox(width: 9),
        ],
        Text(
          link.label.text(context.l10n),
          key: const Key('camera-pill-state'),
          style: style,
        ),
        if (battery != null) ...[
          const SizedBox(width: 7),
          Icon(batteryIcon(battery), size: 14, color: c.t2),
          const SizedBox(width: 2),
          Text(
            formatBattery(context, battery),
            key: const Key('camera-pill-battery'),
            style: style,
          ),
        ],
      ],
    );
  }
}

/// Material battery glyph for a 0–100 level.
IconData batteryIcon(int percent) {
  if (percent >= 95) return Icons.battery_full_rounded;
  const bars = [
    Icons.battery_0_bar_rounded,
    Icons.battery_1_bar_rounded,
    Icons.battery_2_bar_rounded,
    Icons.battery_3_bar_rounded,
    Icons.battery_4_bar_rounded,
    Icons.battery_5_bar_rounded,
    Icons.battery_6_bar_rounded,
  ];
  return bars[(percent.clamp(0, 94) * bars.length) ~/ 95];
}

/// A 0–100 battery level as a percentage for the current locale (`82%`).
String formatBattery(BuildContext context, int percent) =>
    NumberFormat.percentPattern(Localizations.localeOf(context).toString())
        .format(percent / 100);
