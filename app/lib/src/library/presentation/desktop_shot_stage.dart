import 'package:flutter/services.dart';
import 'package:gr_camera/gr_camera.dart' show GrImageSize;
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/library/domain/shot.dart';
import 'package:grphoto/src/library/domain/shot_selection.dart';
import 'package:grphoto/src/library/presentation/desktop_shot_marks.dart';
import 'package:grphoto/src/library/presentation/shot_cell.dart';
import 'package:grphoto/src/library/presentation/shot_format_label.dart';
import 'package:grphoto/src/library/presentation/shot_pages.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/desktop_pressable.dart';
import 'package:material_ui/material_ui.dart';

/// Shows [page] over the whole desktop window and completes when it closes.
Future<void> coverDesktopWindow(
  BuildContext context, {
  required String name,
  required Widget page,
}) => Navigator.of(context).push(
  PageRouteBuilder<void>(
    settings: RouteSettings(name: name),
    transitionDuration: const Duration(milliseconds: 160),
    reverseTransitionDuration: const Duration(milliseconds: 160),
    pageBuilder: (_, _, _) => page,
    transitionsBuilder: (_, animation, _, child) =>
        FadeTransition(opacity: animation, child: child),
  ),
);

/// Closes the page [coverDesktopWindow] shows, also when a question lies over
/// it.
void uncoverDesktopWindow(BuildContext context) {
  final route = ModalRoute.of(context);
  if (route == null || !route.isActive) return;
  final navigator = Navigator.of(context);
  if (route.isCurrent) {
    navigator.pop();
  } else {
    navigator.removeRoute(route);
  }
}

/// Black all around, in every theme.
class AroundPhoto extends StatelessWidget {
  const new({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) => Theme(
    data: GrColors.of(context).brightness == Brightness.light
        ? grTheme(GrColors.dark)
        : Theme.of(context),
    child: Material(
      color: Colors.black,
      textStyle: const TextStyle(
        fontFamily: GrFonts.ui,
        fontSize: 13,
        height: 1.4,
        color: Colors.white,
      ),
      child: child,
    ),
  );
}

/// The key that plays and pauses the movie on show was pressed.
final class PlayKey extends ChangeNotifier {
  void press() => notifyListeners();
}

/// The current shot of [selection] as large as fits, with an arrow on each
/// side to the one before and after it.
class DesktopShotStage extends StatelessWidget {
  const new({
    required this.serial,
    required this.selection,
    required this.playKey,
    super.key,
    this.active = true,
  });

  static const double _arrowInset = 14;

  final String serial;

  /// Has a current shot.
  final ShotSelection selection;
  final PlayKey playKey;

  /// A movie may play here; one that plays is paused when this ends.
  final bool active;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final place = selection.currentPlace ?? 0;
    return Stack(
      children: [
        Positioned.fill(child: _shot(selection.shots[place])),
        PositionedDirectional(
          start: _arrowInset,
          top: 0,
          bottom: 0,
          child: _Arrow(
            key: const Key('desktop-viewer-previous'),
            icon: Icons.chevron_left_rounded,
            label: l10n.viewerDesktopPrevious,
            onPressed: place == 0 ? null : () => selection.moveBy(-1),
          ),
        ),
        PositionedDirectional(
          end: _arrowInset,
          top: 0,
          bottom: 0,
          child: _Arrow(
            key: const Key('desktop-viewer-next'),
            icon: Icons.chevron_right_rounded,
            label: l10n.viewerDesktopNext,
            onPressed: place == selection.shots.length - 1
                ? null
                : () => selection.moveBy(1),
          ),
        ),
      ],
    );
  }

  Widget _shot(Shot shot) => shot.isVideo
      ? VideoPage(
          key: ValueKey(shot.key),
          serial: serial,
          shot: shot,
          active: active,
          immersed: kAlwaysDismissedAnimation,
          playKey: playKey,
        )
      : PhotoPage(
          key: ValueKey(shot.key),
          serial: serial,
          shot: shot,
          immersed: kAlwaysCompleteAnimation,
          headerVisibility: kAlwaysDismissedAnimation,
          onHold: (_) {},
          onTap: null,
          doubleClickZooms: true,
        );
}

class _Arrow extends StatelessWidget {
  const new({
    required this.icon,
    required this.label,
    required this.onPressed,
    super.key,
  });

  static const double _size = 40;

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Visibility(
    visible: onPressed != null,
    child: Center(
      child: DesktopPressable(
        onPressed: onPressed,
        label: label,
        tooltip: label,
        radius: _size / 2,
        builder: (context, press) => Container(
          width: _size,
          height: _size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: press.hovered
                ? const Color(0xE6333333)
                : const Color(0x99000000),
          ),
          // These two icons turn around by themselves from right to left.
          child: Icon(icon, size: 24, color: Colors.white),
        ),
      ),
    ),
  );
}

/// Left and right, and up and down, go through the shots of [selection].
Map<ShortcutActivator, VoidCallback> arrowKeysOf(
  BuildContext context,
  ShotSelection selection,
) {
  final rtl = Directionality.of(context) == TextDirection.rtl;
  void previous() => selection.moveBy(-1);
  void next() => selection.moveBy(1);
  return {
    const SingleActivator(LogicalKeyboardKey.arrowLeft): rtl ? next : previous,
    const SingleActivator(LogicalKeyboardKey.arrowRight): rtl ? previous : next,
    const SingleActivator(LogicalKeyboardKey.arrowUp): previous,
    const SingleActivator(LogicalKeyboardKey.arrowDown): next,
  };
}

/// The shots around the current one of [selection], which stays in the middle.
/// Those chosen have a tick.
class DesktopShotStrip extends StatelessWidget {
  const new({required this.serial, required this.selection, super.key});

  static const double height = 78;
  static const _thumb = Size(81, 54);
  static const double _gap = 6;

  final String serial;
  final ShotSelection selection;

  @override
  Widget build(BuildContext context) {
    final shots = selection.shots;
    final current = selection.currentPlace ?? 0;
    return SizedBox(
      height: height,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final step = _thumb.width + _gap;
          final aside = ((constraints.maxWidth - _thumb.width) / 2 / step)
              .ceil()
              .clamp(0, 12);
          final middle = (constraints.maxWidth - _thumb.width) / 2;
          return Stack(
            children: [
              for (
                var i = (current - aside).clamp(0, shots.length);
                i <= current + aside && i < shots.length;
                i++
              )
                PositionedDirectional(
                  key: ValueKey(shots[i].key),
                  start: middle + (i - current) * step,
                  top: (height - _thumb.height) / 2,
                  width: _thumb.width,
                  height: _thumb.height,
                  child: _thumbOf(context, shots[i], current: i == current),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _thumbOf(BuildContext context, Shot shot, {required bool current}) {
    final c = GrColors.of(context);
    final picked = selection.contains(shot);
    return DesktopPressable(
      onPressed: () => selection.show(shot.key),
      radius: 5,
      selected: current,
      label: context.l10n.libraryShotSemantics(
        formatLabel(context, shot.format),
        shot.primary.name,
      ),
      builder: (context, press) => Opacity(
        opacity: current || press.hovered ? 1 : .72,
        child: Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: c.s2,
            borderRadius: BorderRadius.circular(5),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              CameraImage(
                serial: serial,
                file: shot.primary,
                size: GrImageSize.thumb,
              ),
              if (picked) ...[
                const SelectedShotTint(),
                PositionedDirectional(
                  top: 4,
                  end: 4,
                  child: cellBadge(c, CellMark.selected)!,
                ),
              ],
              if (current)
                ActiveShotRing(radius: BorderRadius.circular(5), width: 2),
            ],
          ),
        ),
      ),
    );
  }
}
