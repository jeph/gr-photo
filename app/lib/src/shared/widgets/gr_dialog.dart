import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/desktop_button.dart';
import 'package:grphoto/src/shared/widgets/desktop_sheet.dart';
import 'package:grphoto/src/shared/window/desktop_layout.dart';
import 'package:material_ui/material_ui.dart';

const double _actionGap = 8;

const double _labelInset = 16;

/// Whether two buttons fit side by side is measured with this style, so
/// they use it as it is.
const _labelStyle = TextStyle(
  fontFamily: GrFonts.ui,
  fontSize: 15,
  fontWeight: FontWeight.w600,
);

/// A question, a notice or a request for text. Where the screen is too
/// short, what is above the buttons scrolls and the buttons stay in reach.
///
/// The last action is the answer and sits at the trailing edge. Where the
/// labels do not fit side by side, the buttons stack with the answer on
/// top.
///
/// In the desktop layout it is a [DesktopSheet] with [DesktopButton]s.
class GrDialog extends StatelessWidget {
  const new({
    required this.title,
    required this.actions,
    super.key,
    this.message,
    this.content,
  });

  final String title;

  final String? message;

  final Widget? content;

  /// In reading order, the answer last.
  final List<GrDialogAction> actions;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final message = this.message;
    final content = this.content;
    if (usesDesktopLayout) {
      return DesktopSheet(
        title: title,
        message: message,
        width: 420,
        actions: actions,
        children: [?content],
      );
    }
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      constraints: const BoxConstraints(minWidth: 280, maxWidth: 400),
      child: Semantics(
        scopesRoute: true,
        explicitChildNodes: true,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: c.s1,
            borderRadius: BorderRadius.circular(GrRadii.xl),
            border: Border.all(color: c.line2),
            boxShadow: [
              BoxShadow(
                color: c.shadow,
                blurRadius: 48,
                offset: const Offset(0, 18),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // The padding is inside, so the halo of a focused field is not
              // cut off at the edges.
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 22, 20, 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Semantics(
                        namesRoute: true,
                        header: true,
                        child: Text(
                          title,
                          style: const TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -.2,
                            height: 1.25,
                          ),
                        ),
                      ),
                      if (message != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(
                            message,
                            style: TextStyle(
                              fontSize: 14.5,
                              height: 1.5,
                              color: c.t2,
                            ),
                          ),
                        ),
                      if (content != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 16),
                          child: content,
                        ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
                child: _Actions(actions),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Actions extends StatelessWidget {
  const new(this.actions);

  final List<GrDialogAction> actions;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final gaps = _actionGap * (actions.length - 1);
      final share =
          (constraints.maxWidth - gaps) / actions.length - 2 * _labelInset;
      final fit = actions.every((a) => _labelWidth(context, a.label) <= share);
      if (!fit) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: _actionGap,
          children: actions.reversed.toList(),
        );
      }
      return Row(
        spacing: _actionGap,
        children: [for (final action in actions) Expanded(child: action)],
      );
    },
  );

  double _labelWidth(BuildContext context, String label) {
    final painter = TextPainter(
      text: TextSpan(text: label, style: _labelStyle),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }
}

enum _ActionRole { plain, answer, destructive }

/// A button of a [GrDialog]. The plain one leaves things as they are
/// (Cancel, Not now); [GrDialogAction.answer] does what the dialog is
/// about, and [GrDialogAction.destructive] does it where it deletes
/// something.
class GrDialogAction extends StatelessWidget {
  const new({required this.label, required this.onPressed, super.key})
    : _role = _ActionRole.plain;

  const new answer({required this.label, required this.onPressed, super.key})
    : _role = _ActionRole.answer;

  const new destructive({
    required this.label,
    required this.onPressed,
    super.key,
  }) : _role = _ActionRole.destructive;

  final String label;

  final VoidCallback? onPressed;

  final _ActionRole _role;

  @override
  Widget build(BuildContext context) {
    if (usesDesktopLayout) {
      return switch (_role) {
        _ActionRole.plain => DesktopButton(label: label, onPressed: onPressed),
        _ActionRole.answer => DesktopButton.primary(
          label: label,
          onPressed: onPressed,
        ),
        _ActionRole.destructive => DesktopButton.danger(
          label: label,
          onPressed: onPressed,
        ),
      };
    }
    final c = GrColors.of(context);
    const padding = EdgeInsets.symmetric(horizontal: _labelInset);
    final text = Text(label, textAlign: TextAlign.center);
    return switch (_role) {
      _ActionRole.plain => OutlinedButton(
        style: OutlinedButton.styleFrom(
          padding: padding,
          textStyle: _labelStyle,
        ),
        onPressed: onPressed,
        child: text,
      ),
      _ActionRole.answer => FilledButton(
        style: FilledButton.styleFrom(padding: padding, textStyle: _labelStyle),
        onPressed: onPressed,
        child: text,
      ),
      _ActionRole.destructive => FilledButton(
        style: FilledButton.styleFrom(
          backgroundColor: Color.alphaBlend(
            c.danger.withValues(alpha: .13),
            c.s1,
          ),
          foregroundColor: c.danger,
          side: BorderSide(color: c.danger.withValues(alpha: .38)),
          padding: padding,
          textStyle: _labelStyle,
        ),
        onPressed: onPressed,
        child: text,
      ),
    };
  }
}
