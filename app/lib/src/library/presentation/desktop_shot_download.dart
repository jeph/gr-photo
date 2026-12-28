import 'dart:async';

import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/downloads/domain/save_destination.dart';
import 'package:grphoto/src/library/domain/shot.dart';
import 'package:grphoto/src/library/domain/shot_selection.dart';
import 'package:grphoto/src/library/presentation/library_context.dart';
import 'package:grphoto/src/library/presentation/shot_download.dart';
import 'package:grphoto/src/shared/format/format.dart';
import 'package:grphoto/src/shared/scope.dart';
import 'package:grphoto/src/shared/widgets/desktop_button.dart';
import 'package:grphoto/src/shared/widgets/desktop_menu.dart';
import 'package:material_ui/material_ui.dart';

/// Which files of several shots to download, chosen as on the phone: a kind of
/// file, or all there are.
enum ShotFiles {
  jpeg({FileKind.jpeg}),
  raw({FileKind.raw}),
  movie({FileKind.movie}),
  all({FileKind.jpeg, FileKind.raw, FileKind.movie});

  new(this.kinds);

  final Set<FileKind> kinds;

  String label(AppLocalizations l10n) => switch (this) {
    ShotFiles.jpeg => l10n.libraryFormatJpeg,
    ShotFiles.raw => l10n.libraryFormatRaw,
    ShotFiles.movie => l10n.libraryFormatVideo,
    ShotFiles.all => l10n.libraryFilterAll,
  };

  List<CameraFile> of(List<Shot> shots) => [
    for (final s in shots)
      for (final kind in kinds) ...s.filesOf(kind),
  ];

  /// Those of [of] that are not in [queued].
  List<CameraFile> wanted(List<Shot> shots, Set<CameraFile> queued) => [
    for (final f in of(shots))
      if (!queued.contains(f)) f,
  ];

  /// The answers there are for [shots]; none when all their files are of one
  /// kind, and there is nothing to ask.
  static List<ShotFiles> choices(List<Shot> shots) {
    bool has(ShotFiles files) => files.of(shots).isNotEmpty;
    final kinds = [jpeg, raw, movie].where(has).length;
    return kinds < 2 ? const [] : [jpeg, raw, if (has(movie)) movie, all];
  }
}

/// Downloads the shots chosen in [selection], or without any the one looked
/// at. It is rebuilt with [selection] and the listing.
class DesktopSelectionDownloadButton extends StatelessWidget {
  const new({required this.serial, required this.selection, super.key});

  static const _key = Key('library-download');

  final String serial;
  final ShotSelection selection;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return _SteadyWidth(
      // The widest it usually is.
      like: DesktopButton.primary(
        icon: Icons.download_rounded,
        label: l10n.libraryDesktopDownloadCount(formatCount(context, 99)),
        trailingIcon: Icons.expand_more_rounded,
        onPressed: null,
      ),
      child: _button(context),
    );
  }

  Widget _button(BuildContext context) {
    final model = Provided.of<LibraryContext>(context).model;
    final chosen = selection.chosenOf(model.shots ?? const []);
    if (chosen.isNotEmpty) {
      return DesktopShotsDownloadButton(
        key: _key,
        serial: serial,
        shots: chosen,
      );
    }
    final current = selection.current;
    if (current != null) {
      return DesktopShotDownloadButton(
        key: _key,
        serial: serial,
        shot: current,
      );
    }
    return DesktopButton.primary(
      key: _key,
      icon: Icons.download_rounded,
      label: context.l10n.viewerDownload,
      onPressed: null,
    );
  }
}

/// [child] at least as wide as [like], so that what is before it does not move
/// each time it says something else.
class _SteadyWidth extends StatelessWidget {
  const new({required this.like, required this.child});

  final Widget like;
  final Widget child;

  @override
  Widget build(BuildContext context) => IntrinsicWidth(
    child: Stack(
      fit: StackFit.passthrough,
      children: [
        ExcludeSemantics(
          child: Visibility.maintain(visible: false, child: like),
        ),
        child,
      ],
    ),
  );
}

/// Downloads one shot. For a RAW+JPEG pair it opens a menu of which files.
class DesktopShotDownloadButton extends StatelessWidget {
  const new({required this.serial, required this.shot, super.key});

  final String serial;
  final Shot shot;

  @override
  Widget build(BuildContext context) {
    final library = Provided.of<LibraryContext>(context);
    final engine = library.engine;
    return ListenableBuilder(
      listenable: Listenable.merge([engine, library.model]),
      builder: (context, _) {
        final download = ShotDownload.of(
          context.l10n,
          engine: engine,
          serial: serial,
          shot: shot,
        );
        return _DownloadButton(
          icon: download.icon,
          label: download.label,
          choices: [
            if (shot.isPair)
              for (final choice in downloadChoices(
                context,
                engine: engine,
                model: library.model,
                serial: serial,
                shot: shot,
              ))
                DesktopMenuAction(
                  label: choice.label,
                  detail: choice.detail,
                  onSelected: choice.wanted.isEmpty
                      ? null
                      : () => unawaited(
                          engine.enqueueFiles(serial, shot, choice.wanted),
                        ),
                ),
          ],
          starter: (choose) => download.starter(choose: choose),
        );
      },
    );
  }
}

/// Downloads several shots. When they have files of more than one kind it
/// opens a menu of which, each with how many files that is.
class DesktopShotsDownloadButton extends StatelessWidget {
  const new({required this.serial, required this.shots, super.key});

  final String serial;
  final List<Shot> shots;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final library = Provided.of<LibraryContext>(context);
    final engine = library.engine;
    return ListenableBuilder(
      listenable: Listenable.merge([engine, library.model]),
      builder: (context, _) {
        final queued = engine.queuedFiles(serial);
        final choices = [
          for (final files in ShotFiles.choices(shots))
            _choice(context, library, files, queued),
        ];
        final done = choices.isEmpty
            ? ShotFiles.all.wanted(shots, queued).isEmpty
            : choices.every((c) => c.onSelected == null);
        final folder = switch (engine.destination()) {
          SaveToAlbum(:final name) => l10n.settingsDesktopPicturesFolder(name),
          SaveFolder(:final name) => name,
        };
        return Tooltip(
          message: l10n.libraryDesktopSavesTo(folder),
          waitDuration: const Duration(milliseconds: 600),
          excludeFromSemantics: true,
          child: _DownloadButton(
            icon: Icons.download_rounded,
            label: l10n.libraryDesktopDownloadCount(
              formatCount(context, shots.length),
            ),
            choices: choices,
            starter: (choose) => done
                ? null
                : choices.isEmpty
                ? () => unawaited(engine.enqueue(serial, shots))
                : choose,
          ),
        );
      },
    );
  }

  /// With how many files that is, as under the phone's buttons:
  /// '3 files · 24 MB'.
  DesktopMenuAction _choice(
    BuildContext context,
    LibraryContext library,
    ShotFiles files,
    Set<CameraFile> queued,
  ) {
    final l10n = context.l10n;
    final key = Key('download-${files.name}');
    final wanted = files.wanted(shots, queued);
    if (wanted.isEmpty) {
      return DesktopMenuAction(
        key: key,
        label: files.label(l10n),
        detail: files.of(shots).isEmpty
            ? l10n.libraryKindNoneSelected
            : l10n.libraryKindQueued,
        onSelected: null,
      );
    }
    final bytes = library.model.sizeOf(wanted);
    return DesktopMenuAction(
      key: key,
      label: files.label(l10n),
      detail: [
        l10n.libraryFileCount(wanted.length),
        if (bytes != null) formatBytes(context, bytes),
      ].join(' · '),
      onSelected: () =>
          unawaited(library.engine.enqueue(serial, shots, kinds: files.kinds)),
    );
  }
}

/// The button of both, with a menu of [choices] when there are any.
class _DownloadButton extends StatelessWidget {
  const new({
    required this.icon,
    required this.label,
    required this.choices,
    required this.starter,
  });

  final IconData icon;
  final String label;
  final List<DesktopMenuAction> choices;

  /// What a press does, which is given how to open the menu; null disables
  /// the button.
  final VoidCallback? Function(Future<void> Function() choose) starter;

  @override
  Widget build(BuildContext context) => DesktopActionMenu(
    actions: choices,
    builder: (context, open) => DesktopButton.primary(
      icon: icon,
      label: label,
      trailingIcon: choices.isEmpty ? null : Icons.expand_more_rounded,
      onPressed: starter(() async => open()),
    ),
  );
}

/// How the menu of a right click on [shot] downloads it. A submenu would hide
/// which files a pair has, so each answer is a command.
List<DesktopMenuAction> shotDownloadCommands(
  BuildContext context,
  LibraryContext library,
  String serial,
  Shot shot,
) {
  final l10n = context.l10n;
  if (shot.isPair) {
    return [
      for (final choice in downloadChoices(
        context,
        engine: library.engine,
        model: library.model,
        serial: serial,
        shot: shot,
      ))
        if (choice.wanted.isNotEmpty)
          DesktopMenuAction(
            label: l10n.libraryDesktopDownloadKind(choice.label),
            onSelected: () => unawaited(
              library.engine.enqueueFiles(serial, shot, choice.wanted),
            ),
          ),
    ];
  }
  final download = ShotDownload.of(
    l10n,
    engine: library.engine,
    serial: serial,
    shot: shot,
  );
  return [
    if (download.starter(choose: () => Future.syncValue(null)) case final run?)
      DesktopMenuAction(label: download.label, onSelected: run),
  ];
}

/// The same for several [shots].
List<DesktopMenuAction> shotsDownloadCommands(
  BuildContext context,
  LibraryContext library,
  String serial,
  List<Shot> shots,
) {
  final l10n = context.l10n;
  final engine = library.engine;
  final queued = engine.queuedFiles(serial);
  final choices = ShotFiles.choices(shots);
  return [
    for (final files in choices.isEmpty ? [ShotFiles.all] : choices)
      if (files.wanted(shots, queued).isNotEmpty)
        DesktopMenuAction(
          label: files == ShotFiles.all
              ? l10n.libraryDesktopDownloadAll
              : l10n.libraryDesktopDownloadKind(files.label(l10n)),
          onSelected: () =>
              unawaited(engine.enqueue(serial, shots, kinds: files.kinds)),
        ),
  ];
}
