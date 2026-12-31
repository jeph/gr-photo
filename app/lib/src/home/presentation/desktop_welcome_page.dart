import 'dart:async';

import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/cameras/presentation/camera_identity.dart';
import 'package:grphoto/src/home/presentation/welcome_photos.dart';
import 'package:grphoto/src/pairing/presentation/desktop_pairing_sheet.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/desktop_button.dart';
import 'package:grphoto/src/shared/widgets/window_drag_area.dart';
import 'package:grphoto/src/shared/window/desktop_layout.dart';
import 'package:material_ui/material_ui.dart';

/// The desktop window until a camera is paired, without the sidebar: photos
/// on one side, what the app does and the way to add a camera on the other.
class DesktopWelcomePage extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) => Material(
    color: GrColors.of(context).bg,
    child: const Stack(
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(flex: 5, child: WelcomePhotos()),
            Expanded(flex: 4, child: _Words()),
          ],
        ),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: WindowDragArea.titleBarHeight,
          child: WindowDragArea(),
        ),
      ],
    ),
  );
}

class _Words extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    return Center(
      child: SingleChildScrollView(
        key: const Key('cameras-welcome'),
        padding: const EdgeInsets.all(48),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              l10n.camerasWelcomeWordmark,
              style: GrFonts.monoStyle(context).copyWith(letterSpacing: 1.7),
            ),
            const SizedBox(height: 16),
            Semantics(
              header: true,
              child: Text(
                l10n.camerasWelcomeTitle(thisDevice),
                style: TextStyle(
                  fontSize: 36,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -1,
                  height: 1.1,
                  color: c.t1,
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              l10n.camerasWelcomeBody,
              style: TextStyle(fontSize: 15, height: 1.55, color: c.t2),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _Model(l10n.camerasWelcomeModelGr3),
                _Model(l10n.camerasWelcomeModelGr3x),
                _Model(l10n.camerasWelcomeModelGr4),
                _Model(l10n.camerasWelcomeModelGr2, experimental: true),
              ],
            ),
            const SizedBox(height: 24),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: DesktopButton.primary(
                key: const Key('cameras-add'),
                icon: Icons.add_rounded,
                label: l10n.camerasAddCamera,
                size: DesktopButtonSize.large,
                onPressed: () => unawaited(DesktopPairingSheet.show(context)),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              l10n.camerasWelcomeHint,
              style: TextStyle(fontSize: 13, height: 1.4, color: c.t3),
            ),
          ],
        ),
      ),
    );
  }
}

class _Model extends StatelessWidget {
  const new(this.name, {this.experimental = false});

  final String name;
  final bool experimental;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
      decoration: BoxDecoration(
        color: c.s2,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.line),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: [
          Text(
            name,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w500,
              color: c.t2,
            ),
          ),
          if (experimental) const ExperimentalBadge(small: true),
        ],
      ),
    );
  }
}
