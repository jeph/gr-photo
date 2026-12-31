import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:material_ui/material_ui.dart';

/// Shows a [DesktopSheet] in the middle of the window, over a scrim. Esc and
/// a click beside it close it with null, unless it must be answered
/// ([dismissible] false).
Future<T?> showDesktopSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  bool dismissible = true,
}) => showDialog<T>(
  context: context,
  barrierDismissible: dismissible,
  barrierColor: GrColors.of(context).dim,
  builder: builder,
);

/// A question or a step over the window: a title, what it is about and the
/// buttons ([actions], the answer last). Where the window is too low, what is
/// above the buttons scrolls.
class DesktopSheet extends StatelessWidget {
  const new({
    required this.title,
    super.key,
    this.header,
    this.badge,
    this.message,
    this.children = const [],
    this.status,
    this.actions = const [],
    this.width = 560,
    this.centered = false,
  });

  static const double _gap = 18;

  final String title;

  /// Above the title, such as the steps of a flow.
  final Widget? header;

  /// After [title], and under it where there is no room.
  final Widget? badge;
  final String? message;

  final List<Widget> children;

  /// How far it is or what went wrong: over the buttons, where it is in view
  /// however low the window is.
  final Widget? status;
  final List<Widget> actions;

  /// 420 for a short question.
  final double width;

  /// Puts [title] and [message] in the middle, under a picture in [header].
  final bool centered;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.all(20),
      constraints: BoxConstraints.tightFor(width: width),
      child: Semantics(
        scopesRoute: true,
        explicitChildNodes: true,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: c.s1,
            borderRadius: BorderRadius.circular(GrRadii.lg),
            border: Border.all(color: c.line2),
            boxShadow: const [
              BoxShadow(
                color: Color(0x88000000),
                blurRadius: 70,
                offset: Offset(0, 24),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(28, 26, 28, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: _gap,
                    children: [
                      ?header,
                      _Heading(
                        title: title,
                        badge: badge,
                        message: message,
                        align: centered ? TextAlign.center : TextAlign.start,
                      ),
                      ...children,
                    ],
                  ),
                ),
              ),
              if (status case final status?)
                Padding(
                  padding: const EdgeInsets.fromLTRB(28, _gap, 28, 0),
                  child: status,
                ),
              if (actions.isEmpty)
                const SizedBox(height: 22)
              else
                Padding(
                  padding: const EdgeInsets.fromLTRB(28, _gap + 2, 28, 22),
                  child: OverflowBar(
                    alignment: MainAxisAlignment.end,
                    overflowAlignment: OverflowBarAlignment.end,
                    spacing: 10,
                    overflowSpacing: 8,
                    children: actions,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Heading extends StatelessWidget {
  const new({
    required this.title,
    required this.badge,
    required this.message,
    required this.align,
  });

  final String title;
  final Widget? badge;
  final String? message;
  final TextAlign align;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 6,
    children: [
      Wrap(
        spacing: 10,
        runSpacing: 4,
        alignment: align == TextAlign.center
            ? WrapAlignment.center
            : WrapAlignment.start,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Semantics(
            namesRoute: true,
            header: true,
            child: Text(
              title,
              textAlign: align,
              style: const TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w700,
                letterSpacing: -.3,
                height: 1.25,
              ),
            ),
          ),
          ?badge,
        ],
      ),
      if (message case final message?)
        Text(
          message,
          textAlign: align,
          style: TextStyle(
            fontSize: 13.5,
            height: 1.55,
            color: GrColors.of(context).t2,
          ),
        ),
    ],
  );
}
