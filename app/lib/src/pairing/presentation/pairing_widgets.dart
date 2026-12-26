import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:material_ui/material_ui.dart';

/// Top bar of a pairing page: optional leading and trailing buttons around
/// the `n of 4` counter.
class PairingTopBar extends StatelessWidget {
  const new({required this.step, super.key, this.leading, this.trailing});

  final int step;
  final Widget? leading;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(18, 6, 18, 0),
    child: Row(
      children: [
        SizedBox(width: 36, height: 36, child: leading),
        Expanded(
          child: Text(
            context.l10n.pairingStepCounter(step, PairingTopBar.stepCount),
            textAlign: TextAlign.center,
            style: GrFonts.monoStyle(context),
          ),
        ),
        SizedBox(width: 36, height: 36, child: trailing),
      ],
    ),
  );

  /// Pages in the pairing flow, the last being the done page.
  static const stepCount = 4;
}

/// Large title with an explanatory paragraph under it.
class PairingHeadline extends StatelessWidget {
  const new({
    required this.title,
    required this.body,
    super.key,
    this.center = false,
  });

  final String title;

  /// Paragraph under the title. Parts between `<b>` and `</b>` (the words
  /// the user must find on screen or on the camera) are drawn bold in the
  /// primary text colour.
  final String body;
  final bool center;

  static final _bold = RegExp('<b>(.*?)</b>');

  /// [body] as spans, with its `<b>` parts in [bold].
  List<TextSpan> _spans(TextStyle bold) {
    final spans = <TextSpan>[];
    var start = 0;
    for (final match in _bold.allMatches(body)) {
      if (match.start > start) {
        spans.add(TextSpan(text: body.substring(start, match.start)));
      }
      spans.add(TextSpan(text: match[1], style: bold));
      start = match.end;
    }
    if (start < body.length) spans.add(TextSpan(text: body.substring(start)));
    return spans;
  }

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final align = center ? TextAlign.center : TextAlign.start;
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 26, 28, 0),
      child: Column(
        crossAxisAlignment: center
            ? CrossAxisAlignment.center
            : CrossAxisAlignment.start,
        children: [
          Text(
            title,
            textAlign: align,
            style: TextStyle(
              fontSize: 26,
              fontWeight: FontWeight.w700,
              letterSpacing: -.5,
              height: 1.2,
              color: c.t1,
            ),
          ),
          if (body.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text.rich(
              TextSpan(
                children: _spans(
                  TextStyle(color: c.t1, fontWeight: FontWeight.w700),
                ),
              ),
              textAlign: align,
              style: TextStyle(fontSize: 15, height: 1.5, color: c.t2),
            ),
          ],
        ],
      ),
    );
  }
}

/// Concentric rings around a Bluetooth glyph (mock `b-pair-find`).
class RadarHero extends StatelessWidget {
  const new({super.key, this.icon = Icons.bluetooth_rounded});

  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    Widget ring(double size, Widget child) => Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: c.line2),
      ),
      alignment: Alignment.center,
      child: child,
    );
    return Center(
      child: ring(
        180,
        ring(
          124,
          Container(
            width: 70,
            height: 70,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: c.accentSoft,
            ),
            child: Icon(icon, size: 30, color: c.accent),
          ),
        ),
      ),
    );
  }
}

/// A drawing of the camera's rear screen inside a card, so the user knows
/// what to look for on the camera (mock `b-pair`, `b-pair-code`).
class CameraScreenHero extends StatelessWidget {
  const new pairingMenu({super.key}) : _code = false, okButton = false;

  /// The screen showing the pairing code. A camera that waits for OK to be
  /// pressed shows the button under the code ([okButton]); one whose code
  /// is typed on the phone shows the code alone.
  const new authenticationCode({super.key, this.okButton = true})
    : _code = true;

  final bool _code;

  /// Whether the code screen offers OK.
  final bool okButton;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    // The camera's own screen is black in both themes.
    const label = TextStyle(
      fontSize: 9,
      fontWeight: FontWeight.w600,
      letterSpacing: .4,
      color: Color(0xFFAAAAAA),
    );
    final screen = _code
        ? Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                l10n.pairingCameraScreenCodeTitle,
                softWrap: false,
                style: label,
              ),
              const SizedBox(height: 10),
              // Placeholder digits: a sample code could be mistaken for the
              // camera's.
              Text(
                '• • • • • •',
                softWrap: false,
                style: GrFonts.monoStyle(
                  context,
                  size: 18,
                  color: Colors.white,
                ),
              ),
              if (okButton) ...[
                const SizedBox(height: 10),
                _menuItem(
                  l10n.pairingCameraScreenOk,
                  selected: true,
                  compact: true,
                ),
              ],
            ],
          )
        : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                l10n.pairingCameraScreenPairingTitle,
                softWrap: false,
                style: label,
              ),
              const SizedBox(height: 8),
              _menuItem(l10n.pairingCameraScreenExecutePairing, selected: true),
              const SizedBox(height: 4),
              _menuItem(l10n.pairingCameraScreenPairedDevices, selected: false),
            ],
          );
    return Center(
      child: Container(
        width: 250,
        height: 170,
        decoration: BoxDecoration(
          color: c.s1,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: c.line),
        ),
        alignment: Alignment.center,
        child: Container(
          width: 160,
          height: 106,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFF050505),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: c.line2),
          ),
          // Scaled rather than wrapped, so large text settings or other
          // font metrics shrink the drawing instead of overflowing it.
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: _code ? Alignment.center : Alignment.topLeft,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 134),
              child: IntrinsicWidth(child: screen),
            ),
          ),
        ),
      ),
    );
  }

  static Widget _menuItem(
    String text, {
    required bool selected,
    bool compact = false,
  }) => Container(
    padding: EdgeInsets.symmetric(horizontal: compact ? 14 : 7, vertical: 4),
    decoration: BoxDecoration(
      color: selected ? const Color(0xFFEDEDED) : const Color(0xFF2A2A2E),
      borderRadius: BorderRadius.circular(4),
    ),
    child: Text(
      text,
      softWrap: false,
      style: TextStyle(
        fontSize: 10,
        fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
        color: selected ? const Color(0xFF111111) : const Color(0xFFDDDDDD),
      ),
    ),
  );
}
