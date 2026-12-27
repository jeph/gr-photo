import 'dart:async';

import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/connection/domain/connection_controller.dart';
import 'package:grphoto/src/downloads/domain/save_destination.dart';
import 'package:grphoto/src/library/domain/shot.dart';
import 'package:grphoto/src/library/presentation/desktop_shot_download.dart';
import 'package:grphoto/src/library/presentation/library_context.dart';
import 'package:grphoto/src/library/presentation/shot_cell.dart';
import 'package:grphoto/src/library/presentation/shot_facts.dart';
import 'package:grphoto/src/library/presentation/shot_image_control.dart';
import 'package:grphoto/src/looks/presentation/look_spec.dart';
import 'package:grphoto/src/shared/format/format.dart';
import 'package:grphoto/src/shared/scope.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/desktop_button.dart';
import 'package:grphoto/src/shared/widgets/desktop_card.dart';
import 'package:grphoto/src/shared/widgets/desktop_scaffold.dart';
import 'package:grphoto/src/shared/widgets/desktop_segmented.dart';
import 'package:grphoto/src/shared/widgets/image_orientation.dart';
import 'package:material_ui/material_ui.dart';

/// Beside the desktop grid: what the chosen shots are and what can be done
/// with them.
class DesktopShotPanel extends StatelessWidget {
  const new({
    required this.serial,
    required this.chosen,
    required this.files,
    required this.onFiles,
    required this.onOpen,
    super.key,
  });

  /// Null without a listing.
  final String? serial;
  final List<Shot> chosen;

  /// Which files of several shots to download.
  final ShotFiles files;
  final ValueChanged<ShotFiles> onFiles;

  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final serial = this.serial;
    if (serial == null || chosen.isEmpty) return const _NothingChosen();
    if (chosen.length > 1) {
      return _SeveralShots(
        serial: serial,
        shots: chosen,
        files: files,
        onFiles: onFiles,
      );
    }
    final shot = chosen.single;
    return DesktopSidePanel(
      key: ValueKey(shot.key),
      footer: DesktopButton(
        key: const Key('panel-open'),
        icon: Icons.fullscreen_rounded,
        label: context.l10n.libraryDesktopOpen,
        onPressed: onOpen,
      ),
      children: [
        _Picture(serial: serial, shot: shot),
        DesktopShotDetails(shot: shot),
      ],
    );
  }
}

class _NothingChosen extends StatelessWidget {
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

class _Picture extends StatelessWidget {
  const new({required this.serial, required this.shot});

  static const double _maxHeight = 250;

  final String serial;
  final Shot shot;

  @override
  Widget build(BuildContext context) {
    final model = Provided.of<LibraryContext>(context).model;
    return ListenableBuilder(
      listenable: model,
      builder: (context, _) {
        final upright = switch (model.info(shot.primary)?.orientation) {
          final o? => orientationSwapsAxes(o),
          null => false,
        };
        return ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: ColoredBox(
            color: GrColors.of(context).s2,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: _maxHeight),
              child: AspectRatio(
                aspectRatio: upright ? 1 : 3 / 2,
                child: CameraImage(
                  serial: serial,
                  file: shot.primary,
                  size: shot.gridSize,
                  fit: BoxFit.contain,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Name, date, facts and Image Control of one shot, below each other. Another
/// shot needs another key.
///
/// Asks the camera only once the shot stays chosen: moving through many with
/// an arrow key would ask it for each.
class DesktopShotDetails extends StatefulWidget {
  const new({required this.shot, super.key});

  final Shot shot;

  @override
  State<DesktopShotDetails> createState() => _DesktopShotDetailsState();
}

/// How long shots stay chosen before the camera is asked about them.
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

class _SeveralShots extends StatefulWidget {
  const new({
    required this.serial,
    required this.shots,
    required this.files,
    required this.onFiles,
  });

  final String serial;
  final List<Shot> shots;
  final ShotFiles files;
  final ValueChanged<ShotFiles> onFiles;

  @override
  State<_SeveralShots> createState() => _SeveralShotsState();
}

class _SeveralShotsState extends State<_SeveralShots> {
  /// Up to this many files the camera is asked for sizes it has not told yet;
  /// for more the panel leaves the size out rather than keep it busy
  /// \[design\].
  static const _mostAsked = 200;

  late final LibraryContext _library = Provided.of(context);
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _askSoon();
  }

  @override
  void didUpdateWidget(_SeveralShots old) {
    super.didUpdateWidget(old);
    if (old.shots.length != widget.shots.length ||
        old.shots.first != widget.shots.first ||
        old.files != widget.files) {
      _askSoon();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _askSoon() {
    _timer?.cancel();
    _timer = Timer(_pause, () {
      final files = widget.files.of(widget.shots);
      if (files.length > _mostAsked) return;
      for (final f in files) {
        if (_library.model.info(f) == null) {
          unawaited(_library.model.ensureInfo(f));
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    final shots = widget.shots;
    return ListenableBuilder(
      listenable: _library.model,
      builder: (context, _) {
        final files = widget.files.of(shots);
        final bytes = _library.model.sizeOf(files);
        return DesktopSidePanel(
          children: [
            _Pictures(serial: widget.serial, shots: shots.take(4).toList()),
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 2,
              children: [
                Text(
                  l10n.librarySelectedCount(shots.length),
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  [
                    l10n.libraryFileCount(files.length),
                    if (bytes != null && files.isNotEmpty)
                      formatBytes(context, bytes),
                  ].join(' · '),
                  style: TextStyle(color: c.t2),
                ),
              ],
            ),
            if (hasBothKinds(shots))
              DesktopSegmented<ShotFiles>(
                fill: true,
                segments: [
                  DesktopSegment(ShotFiles.jpeg, label: l10n.libraryFormatJpeg),
                  DesktopSegment(ShotFiles.raw, label: l10n.libraryFormatRaw),
                  DesktopSegment(
                    ShotFiles.both,
                    label: l10n.libraryDesktopBoth,
                  ),
                ],
                selected: widget.files,
                onSelect: widget.onFiles,
              ),
            Text(
              l10n.libraryDesktopSavesTo(switch (_library.engine
                  .destination()) {
                SaveToAlbum(:final name) => l10n.settingsDesktopPicturesFolder(
                  name,
                ),
                SaveFolder(:final name) => name,
              }),
              style: TextStyle(fontSize: 12, color: c.t2),
            ),
          ],
        );
      },
    );
  }
}

class _Pictures extends StatelessWidget {
  const new({required this.serial, required this.shots});

  static const double _gap = 6;

  final String serial;
  final List<Shot> shots;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = (constraints.maxWidth - _gap) / 2;
        return Wrap(
          spacing: _gap,
          runSpacing: _gap,
          children: [
            for (final shot in shots)
              ClipRRect(
                key: ValueKey(shot.key),
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  width: width,
                  height: width * 2 / 3,
                  color: c.s2,
                  child: CameraImage(
                    serial: serial,
                    file: shot.primary,
                    size: shot.gridSize,
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
