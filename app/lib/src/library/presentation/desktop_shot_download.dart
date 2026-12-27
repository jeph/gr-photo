import 'dart:async';

import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/library/domain/shot.dart';
import 'package:grphoto/src/library/presentation/library_context.dart';
import 'package:grphoto/src/library/presentation/shot_download.dart';
import 'package:grphoto/src/shared/scope.dart';
import 'package:grphoto/src/shared/widgets/desktop_button.dart';
import 'package:grphoto/src/shared/widgets/desktop_menu.dart';
import 'package:material_ui/material_ui.dart';

/// Which files of several shots to download. A movie has only its own, which
/// comes with every answer.
enum ShotFiles {
  jpeg,
  raw,
  both;

  String label(AppLocalizations l10n) => switch (this) {
    ShotFiles.jpeg => l10n.libraryFormatJpeg,
    ShotFiles.raw => l10n.libraryFormatRaw,
    ShotFiles.both => l10n.viewerDownloadBoth,
  };

  Set<FileKind> get kinds => switch (this) {
    ShotFiles.jpeg => const {FileKind.jpeg, FileKind.movie},
    ShotFiles.raw => const {FileKind.raw, FileKind.movie},
    ShotFiles.both => const {FileKind.jpeg, FileKind.raw, FileKind.movie},
  };

  List<CameraFile> of(List<Shot> shots) => [
    for (final s in shots)
      for (final kind in kinds) ...s.filesOf(kind),
  ];
}

/// Whether [ShotFiles] is a question for [shots]: they have both kinds.
bool hasBothKinds(List<Shot> shots) =>
    shots.any((s) => s.hasJpeg) && shots.any((s) => s.hasRaw);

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
        Widget button(VoidCallback? onPressed, {bool opensMenu = false}) =>
            DesktopButton.primary(
              icon: download.icon,
              label: download.label,
              trailingIcon: opensMenu ? Icons.expand_more_rounded : null,
              onPressed: onPressed,
            );
        if (!shot.isPair) {
          return button(download.starter(choose: () => Future.syncValue(null)));
        }
        return DesktopMenu<DownloadChoice>(
          values: _choices(context, library, serial, shot),
          selected: null,
          labelOf: (c) => [c.label, ?c.detail].join(' · '),
          onSelected: (c) =>
              unawaited(engine.enqueueFiles(serial, shot, c.wanted)),
          builder: (context, open) => button(
            download.starter(choose: () async => open?.call()),
            opensMenu: true,
          ),
        );
      },
    );
  }
}

/// The answers for a pair that leave something to download.
List<DownloadChoice> _choices(
  BuildContext context,
  LibraryContext library,
  String serial,
  Shot shot,
) => [
  for (final choice in downloadChoices(
    context,
    engine: library.engine,
    model: library.model,
    serial: serial,
    shot: shot,
  ))
    if (choice.wanted.isNotEmpty) choice,
];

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
      for (final choice in _choices(context, library, serial, shot))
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
