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
    this.message,
    this.children = const [],
    this.actions = const [],
    this.width = 560,
  });

  static const double _gap = 18;

  final String title;

  /// Above the title, such as the steps of a flow.
  final Widget? header;
  final String? message;

  final List<Widget> children;
  final List<Widget> actions;

  /// 420 for a short question.
  final double width;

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
                      _Heading(title: title, message: message),
                      ...children,
                    ],
                  ),
                ),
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
  const new({required this.title, required this.message});

  final String title;
  final String? message;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 6,
    children: [
      Semantics(
        namesRoute: true,
        header: true,
        child: Text(
          title,
          style: const TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w700,
            letterSpacing: -.3,
            height: 1.25,
          ),
        ),
      ),
      if (message case final message?)
        Text(
          message,
          style: TextStyle(
            fontSize: 13.5,
            height: 1.55,
            color: GrColors.of(context).t2,
          ),
        ),
    ],
  );
}
