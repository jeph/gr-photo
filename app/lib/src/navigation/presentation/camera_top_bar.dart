import 'dart:math' as math;

import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/connection/presentation/camera_pill.dart';
import 'package:grphoto/src/settings/presentation/settings_screen.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/scroll_away_header.dart';
import 'package:grphoto/src/shared/widgets/window_layout.dart';
import 'package:material_ui/material_ui.dart';

/// The row at the top of the camera's pages. In a window with a
/// [VerticalBar] it is the camera pill alone: Back and Settings stand in
/// the bar ([CameraBarColumn]).
class CameraTopBar extends StatelessWidget {
  const new({
    super.key,
    this.middle,
    this.pages,
    this.leading = const CameraBackButton(),
    this.trailing = const SettingsButton(),
  });

  /// Centred in the bar, for a page in a window too short to give it a row
  /// of its own. It gets the width that [_minSideWidth] leaves and has to
  /// fit that, by scaling down for example.
  final Widget? middle;

  /// The parts of a wide window with a [VerticalBar]: the camera pill goes
  /// in the first and [middle] at the start of the second, so that neither
  /// crosses a fold. Ignored without [middle].
  final BookFold? pages;

  /// At the bar's ends, where the window has no [VerticalBar] for them.
  final Widget? leading;
  final Widget? trailing;

  /// The room either side of [middle] keeps: the back button and a camera
  /// pill cut down to its icon, the start of the name and the link's state
  /// \[design\].
  static const _minSideWidth = 144.0;

  /// At the default text size.
  static const double height = 6 + 36;

  static const _padding = EdgeInsets.fromLTRB(18, 6, 18, 0);

  @override
  Widget build(BuildContext context) {
    final ownButtons = VerticalBar.of(context) == null;
    final leading = ownButtons ? this.leading : null;
    final trailing = ownButtons ? this.trailing : null;
    final middle = this.middle;
    if (middle == null) {
      return Padding(
        padding: _padding,
        child: Row(
          children: [
            if (leading != null) ...[leading, const SizedBox(width: 8)],
            const Expanded(
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: CameraPill(),
              ),
            ),
            if (trailing != null) ...[const SizedBox(width: 8), trailing],
          ],
        ),
      );
    }
    final pages = this.pages;
    if (pages != null) return _inPages(middle, pages);
    return Padding(
      padding: _padding,
      child: LayoutBuilder(
        builder: (context, bar) => Row(
          children: [
            Expanded(
              child: Row(
                children: [
                  if (leading != null) ...[leading, const SizedBox(width: 8)],
                  const Flexible(child: CameraPill()),
                ],
              ),
            ),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: math.max(0, bar.maxWidth - 2 * _minSideWidth),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: middle,
              ),
            ),
            Expanded(
              child: trailing == null
                  ? const SizedBox.shrink()
                  : Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: trailing,
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _inPages(Widget middle, BookFold pages) => Padding(
    padding: EdgeInsets.only(top: _padding.top),
    child: Row(
      children: [
        SizedBox(
          width: pages.first,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: _padding.left),
            child: const Align(
              alignment: AlignmentDirectional.centerStart,
              heightFactor: 1,
              child: CameraPill(),
            ),
          ),
        ),
        SizedBox(width: pages.gap),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              heightFactor: 1,
              child: middle,
            ),
          ),
        ),
      ],
    ),
  );
}

/// A page of the camera with Back and Settings, and then [more], down the
/// window's [VerticalBar] where it has one ([BarColumn]).
class CameraBarColumn extends StatelessWidget {
  const new({
    required this.child,
    super.key,
    this.more = const [],
    this.buttonsCovered = false,
  });

  final List<Widget> more;
  final Widget child;

  /// [BarColumn.buttonsCovered].
  final bool buttonsCovered;

  @override
  Widget build(BuildContext context) => BarColumn(
    buttons: [const CameraBackButton(), const SettingsButton(), ...more],
    buttonsCovered: buttonsCovered,
    child: child,
  );
}

class CameraBackButton extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) => RoundIconButton(
    key: const Key('camera-back'),
    icon: Icons.arrow_back_ios_new_rounded,
    iconSize: 16,
    label: context.l10n.cameraBarCameras,
    onTap: () => Navigator.of(context).maybePop(),
  );
}

/// [CameraTopBar] as the first sliver of a page that scrolls
/// ([SliverScrollAwayHeader]) \[design\]: Cameras, the link and Settings
/// stay a short scroll away in a long Library.
///
/// The bar has no background \[design\]: its buttons float over the page,
/// which shows, and takes taps, between and around them.
class SliverCameraTopBar extends StatelessWidget {
  const new({super.key});

  /// Under the bar, between its buttons and the start of the page.
  static const _bottomGap = 6.0;

  @override
  Widget build(BuildContext context) => const SliverScrollAwayHeader(
    child: StatusBandBar(
      barHeight: CameraTopBar.height + _bottomGap,
      child: Padding(
        padding: EdgeInsets.only(bottom: _bottomGap),
        child: CameraTopBar(),
      ),
    ),
  );
}

class SettingsButton extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) => RoundIconButton(
    key: const Key('camera-settings'),
    icon: Icons.settings_outlined,
    label: context.l10n.cameraBarSettings,
    onTap: () => Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen())),
  );
}

class RoundIconButton extends StatelessWidget {
  const new({
    required this.icon,
    required this.label,
    required this.onTap,
    super.key,
    this.iconSize = 18,
    this.color,
    this.iconColor,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final double iconSize;

  /// Defaults to the raised surface (`s2`).
  final Color? color;
  final Color? iconColor;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    return Tooltip(
      message: label,
      child: Material(
        color: color ?? c.s2,
        shape: CircleBorder(side: BorderSide(color: c.line)),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(
            width: 36,
            height: 36,
            child: Icon(
              icon,
              size: iconSize,
              color: iconColor ?? c.t1,
              semanticLabel: label,
            ),
          ),
        ),
      ),
    );
  }
}

class PageTitle extends StatelessWidget {
  const new(this.text, {super.key, this.status, this.actions = const []});

  final String text;

  /// A state that comes and goes, such as the Library's Updating…. Beside
  /// the title it leaves the rest of the page where it is \[design\]. It gets
  /// the width the title leaves, never less than [minStatusWidth], and has
  /// to fit that.
  ///
  /// A page passes its status widget in every state, showing nothing in it
  /// between times: otherwise the title could wrap when the status comes,
  /// and move the page after all.
  final Widget? status;

  /// The width [status] always has: room for a spinner.
  static const minStatusWidth = 12.0;

  static const _statusGap = 12.0;

  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final status = this.status;
    final title = Text(
      text,
      style: const TextStyle(
        fontSize: 32,
        fontWeight: FontWeight.w700,
        letterSpacing: -.8,
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 18, 4),
      child: Row(
        children: [
          Expanded(
            child: status == null
                ? title
                : LayoutBuilder(
                    builder: (context, row) => Row(
                      children: [
                        // A long title wraps in the row less the status's
                        // room.
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: math.max(
                              0,
                              row.maxWidth - _statusGap - minStatusWidth,
                            ),
                          ),
                          child: title,
                        ),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsetsDirectional.only(
                              start: _statusGap,
                            ),
                            child: Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: status,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
          ),
          for (final action in actions) ...[const SizedBox(width: 8), action],
        ],
      ),
    );
  }
}
