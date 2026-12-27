import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/library/domain/shot.dart';
import 'package:grphoto/src/library/domain/shot_selection.dart';
import 'package:grphoto/src/library/presentation/library_context.dart';
import 'package:grphoto/src/library/presentation/shot_facts.dart';
import 'package:grphoto/src/library/presentation/shot_pages.dart';
import 'package:grphoto/src/shared/scope.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/desktop_button.dart';
import 'package:material_ui/material_ui.dart';

/// The desktop Library with the photos chosen in [selection] beside each
/// other. Zooming in or moving one does the same to the others. The page
/// rebuilds it with [selection] and ends it once fewer than two are left.
class DesktopShotCompare extends StatefulWidget {
  const new({required this.serial, required this.selection, super.key});

  final String serial;
  final ShotSelection selection;

  /// Up to this many are still large enough to compare \[design\].
  static const _most = 4;

  static bool canCompare(List<Shot> shots) =>
      shots.length >= 2 &&
      shots.length <= _most &&
      shots.every((s) => !s.isVideo);

  @override
  State<DesktopShotCompare> createState() => _DesktopShotCompareState();
}

class _DesktopShotCompareState extends State<DesktopShotCompare> {
  final _transform = TransformationController();

  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final shots = widget.selection.chosenOf(widget.selection.shots);
    // Four in one line would be small.
    final perLine = shots.length == 4 ? 2 : shots.length;
    return Padding(
      padding: const EdgeInsets.all(6),
      child: Column(
        children: [
          for (var i = 0; i < shots.length; i += perLine)
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final shot in shots.skip(i).take(perLine))
                    Expanded(
                      key: ValueKey(shot.key),
                      child: _photo(context, shot),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _photo(BuildContext context, Shot shot) => Padding(
    padding: const EdgeInsets.all(6),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        Expanded(
          child: ClipRect(
            child: PhotoPage(
              serial: widget.serial,
              shot: shot,
              immersed: kAlwaysDismissedAnimation,
              headerVisibility: kAlwaysDismissedAnimation,
              onHold: (_) {},
              onTap: null,
              doubleClickZooms: true,
              transform: _transform,
            ),
          ),
        ),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 6,
          children: [
            _Facts(shot: shot),
            DesktopButton(
              size: DesktopButtonSize.small,
              label: context.l10n.libraryDesktopDeselect,
              onPressed: () => widget.selection.toggle(shot.key),
            ),
          ],
        ),
      ],
    ),
  );
}

class _Facts extends StatelessWidget {
  const new({required this.shot});

  final Shot shot;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final model = Provided.of<LibraryContext>(context).model;
    return ListenableBuilder(
      listenable: model,
      builder: (context, _) => Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: shot.base,
              style: GrFonts.monoStyle(
                context,
                size: 13,
                weight: FontWeight.w500,
                color: c.t1,
              ),
            ),
            TextSpan(
              text: '   ${ShotFacts.of(context, shot, model).taken}',
              style: TextStyle(color: c.t2),
            ),
          ],
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }
}
