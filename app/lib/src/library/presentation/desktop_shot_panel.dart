import 'dart:async';

import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/connection/domain/connection_controller.dart';
import 'package:grphoto/src/library/domain/library_model.dart';
import 'package:grphoto/src/library/domain/shot.dart';
import 'package:grphoto/src/library/domain/shot_selection.dart';
import 'package:grphoto/src/library/presentation/desktop_photo_view.dart';
import 'package:grphoto/src/library/presentation/library_context.dart';
import 'package:grphoto/src/library/presentation/shot_cell.dart';
import 'package:grphoto/src/library/presentation/shot_facts.dart';
import 'package:grphoto/src/library/presentation/shot_image_control.dart';
import 'package:grphoto/src/library/presentation/shot_pages.dart';
import 'package:grphoto/src/library/presentation/shot_place.dart';
import 'package:grphoto/src/looks/presentation/look_spec.dart';
import 'package:grphoto/src/map/presentation/photo_map.dart';
import 'package:grphoto/src/shared/format/format.dart';
import 'package:grphoto/src/shared/scope.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/desktop_button.dart';
import 'package:grphoto/src/shared/widgets/desktop_card.dart';
import 'package:grphoto/src/shared/widgets/desktop_pressable.dart';
import 'package:grphoto/src/shared/widgets/desktop_scaffold.dart';
import 'package:grphoto/src/shared/widgets/image_orientation.dart';
import 'package:material_ui/material_ui.dart';

/// Beside the desktop grid: the shot looked at, large ([photoShown]), and its
/// details ([detailsShown]).
class DesktopShotPanel extends StatelessWidget {
  const new({
    required this.serial,
    required this.selection,
    required this.onOpen,
    required this.photoShown,
    required this.detailsShown,
    required this.playable,
    super.key,
  });

  final String serial;

  /// The page rebuilds this with it.
  final ShotSelection selection;

  /// Shows the shot larger.
  final VoidCallback onOpen;

  final bool photoShown;
  final bool detailsShown;

  /// A movie may play here; one that plays is paused when this ends.
  final bool playable;

  @override
  Widget build(BuildContext context) {
    final shot = selection.current;
    if (shot == null) return const _NoShot();
    return DesktopSidePanel(
      key: ValueKey(shot.key),
      children: [
        if (photoShown) ...[
          _Preview(
            serial: serial,
            shot: shot,
            playable: playable,
            onOpen: onOpen,
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: DesktopPickButton(selection: selection),
          ),
        ],
        if (detailsShown) DesktopShotDetails(shot: shot),
      ],
    );
  }
}

class _NoShot extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) => DesktopSidePanel(
    children: [
      Text(
        context.l10n.libraryDesktopPanelEmpty,
        style: TextStyle(color: GrColors.of(context).t2),
      ),
    ],
  );
}

/// The shot as wide as the panel, which also plays a movie, with the button
/// that opens it in its corner.
class _Preview extends StatelessWidget {
  const new({
    required this.serial,
    required this.shot,
    required this.playable,
    required this.onOpen,
  });

  final String serial;
  final Shot shot;
  final bool playable;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final model = Provided.of<LibraryContext>(context).model;
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: ColoredBox(
        color: GrColors.of(context).s2,
        child: ConstrainedBox(
          // The first facts stay in view.
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .75,
          ),
          child: ListenableBuilder(
            listenable: model,
            builder: (context, child) {
              final upright = switch (model.info(shot.primary)?.orientation) {
                final o? => orientationSwapsAxes(o),
                null => false,
              };
              return AspectRatio(
                aspectRatio: upright ? 1 : 3 / 2,
                child: child,
              );
            },
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (shot.isVideo) _movie() else _photo(),
                PositionedDirectional(
                  top: 8,
                  end: 8,
                  child: _OpenButton(onPressed: onOpen),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _movie() => VideoPage(
    serial: serial,
    shot: shot,
    active: playable,
    immersed: kAlwaysDismissedAnimation,
    compact: true,
  );

  Widget _photo() => GestureDetector(
    excludeFromSemantics: true,
    onDoubleTap: onOpen,
    child: LayoutBuilder(
      builder: (context, box) => CameraImage(
        serial: serial,
        file: shot.primary,
        size: shot.gridSize,
        fit: BoxFit.contain,
        decodeSize: _decodeSize(box.biggest),
        // Only a JPEG's full file decodes.
        sharper: shot.jpeg != null ? GrImageSize.full : null,
      ),
    ),
  );

  /// In coarse steps, so that dragging the panel wider doesn't decode the
  /// photo again at each width \[design\].
  static Size _decodeSize(Size box) {
    const step = 160.0;
    return Size(
      (box.width / step).ceil() * step,
      (box.height / step).ceil() * step,
    );
  }
}

class _OpenButton extends StatelessWidget {
  const new({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final label = context.l10n.libraryDesktopOpen;
    return DesktopPressable(
      key: const Key('panel-open'),
      onPressed: onPressed,
      label: label,
      tooltip: label,
      radius: 7,
      builder: (context, press) => Container(
        width: 28,
        height: 28,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(7),
          color: press.hovered
              ? const Color(0xE6333333)
              : const Color(0x99000000),
        ),
        child: const Icon(
          Icons.open_in_full_rounded,
          size: 15,
          color: Colors.white,
        ),
      ),
    );
  }
}

/// Name, date, facts, place and Image Control of one shot, below each other.
/// Another shot needs another key.
///
/// Asks the camera only once the shot stays there: moving through many with
/// an arrow key would ask it for each.
class DesktopShotDetails extends StatefulWidget {
  const new({required this.shot, super.key});

  final Shot shot;

  @override
  State<DesktopShotDetails> createState() => _DesktopShotDetailsState();
}

/// How long a shot stays before the camera is asked about it.
const _pause = Duration(milliseconds: 250);

class _DesktopShotDetailsState extends State<DesktopShotDetails> {
  late final LibraryContext _library = Provided.of(context);
  late final Timer _timer;
  bool _stayed = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(_pause, () {
      setState(() => _stayed = true);
      _askSize();
      _library.link.addListener(_askSize);
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    _library.link.removeListener(_askSize);
    super.dispose();
  }

  /// The grid asks for a pair's first file only.
  void _askSize() {
    for (final f in widget.shot.files) {
      if (_library.model.info(f) == null) {
        unawaited(_library.model.ensureInfo(f));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    final shot = widget.shot;
    final library = _library;
    final connection = Provided.of<ConnectionController>(context);
    return ListenableBuilder(
      listenable: Listenable.merge([library.model, connection]),
      builder: (context, _) {
        final facts = ShotFacts.of(context, shot, library.model);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              shot.base,
              style: GrFonts.monoStyle(
                context,
                size: 14,
                weight: FontWeight.w500,
                color: c.t1,
              ),
            ),
            const SizedBox(height: 2),
            Text(facts.taken, style: TextStyle(color: c.t2)),
            const SizedBox(height: 14),
            _Fact(l10n.viewerFormat, facts.format),
            _Fact(l10n.viewerSize, facts.size),
            if (facts.length case final length?)
              _Fact(l10n.viewerLength, length),
            if (storageLabel(context, shot.storage) case final storage?)
              _Fact(l10n.connectionSheetStorage, storage),
            _Place(shot: shot, model: library.model, mapped: _stayed),
            if (_stayed &&
                library.model.connected &&
                canReadImageControl(context, shot))
              _ImageControl(shot: shot),
          ],
        );
      },
    );
  }
}

/// Where the shot was taken, on a map once [mapped].
class _Place extends StatelessWidget {
  const new({required this.shot, required this.model, required this.mapped});

  final Shot shot;
  final LibraryModel model;
  final bool mapped;

  @override
  Widget build(BuildContext context) => ShotPlace(
    serial: model.serial,
    shot: shot,
    model: model,
    builder: (context, place) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Fact(context.l10n.geotagSection, _where(context, place?.location)),
        if (mapped && place != null)
          Padding(
            padding: const EdgeInsets.only(top: 5, bottom: 7),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: AspectRatio(
                key: const Key('panel-map'),
                aspectRatio: 8 / 5,
                child: PhotoMap(place: place.location, zoom: place.zoom),
              ),
            ),
          ),
      ],
    ),
  );

  String _where(BuildContext context, GrPhotoLocation? location) {
    if (location != null) {
      // Coordinates have a point in every language, as maps take them.
      return '${location.latitude.toStringAsFixed(5)}, '
          '${location.longitude.toStringAsFixed(5)}';
    }
    final known = model.info(shot.primary) != null;
    return known ? context.l10n.libraryDesktopNoLocation : '…';
  }
}

class _Fact extends StatelessWidget {
  const new(this.name, this.value);

  final String name;
  final String value;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 7),
        child: Row(
          spacing: 14,
          children: [
            Text(name, style: TextStyle(fontSize: 12.5, color: c.t2)),
            Expanded(
              child: Text(
                value,
                textAlign: TextAlign.end,
                style: GrFonts.monoStyle(context, color: c.t1),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ImageControl extends StatelessWidget {
  const new({required this.shot});

  final Shot shot;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    return ShotImageControl(
      shot: shot,
      loading: const SizedBox.shrink(),
      builder: (context, look, onSaveLook) => Padding(
        padding: const EdgeInsets.only(top: 7),
        child: DesktopCard(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 8,
                children: [
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      Text(
                        l10n.viewerImageControl,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      DesktopButton(
                        key: const Key('desktop-save-look'),
                        size: DesktopButtonSize.small,
                        label: l10n.viewerSaveLook,
                        onPressed: onSaveLook,
                      ),
                    ],
                  ),
                  Text(
                    lookSummary(l10n, look),
                    style: TextStyle(fontSize: 12, color: c.t2),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
