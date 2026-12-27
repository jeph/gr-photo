import 'package:flutter/widgets.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/library/domain/library_model.dart';
import 'package:grphoto/src/library/domain/shot.dart';
import 'package:grphoto/src/library/presentation/shot_format_label.dart';
import 'package:grphoto/src/shared/format/format.dart';
import 'package:grphoto/src/shared/window/desktop_layout.dart';

String filterLabel(AppLocalizations l10n, LibraryFilter f) => switch (f) {
  LibraryFilter.all => l10n.libraryFilterAll,
  LibraryFilter.jpeg => l10n.libraryFilterJpeg,
  LibraryFilter.raw => l10n.libraryFilterRaw,
  LibraryFilter.video => l10n.libraryFilterVideo,
  LibraryFilter.notDownloaded => l10n.libraryFilterNotDownloaded,
};

/// Why a Library whose listing was read shows no shots with [filter].
({String title, String body}) emptyLibraryText(
  AppLocalizations l10n,
  LibraryFilter filter,
) => switch (filter) {
  LibraryFilter.all => (
    title: l10n.libraryEmptyTitle,
    body: l10n.libraryEmptyBody,
  ),
  LibraryFilter.notDownloaded => (
    title: l10n.libraryFilterEmptyTitle,
    body: l10n.libraryFilterEmptyNotDownloaded(thisDevice),
  ),
  LibraryFilter.jpeg || LibraryFilter.raw || LibraryFilter.video => (
    title: l10n.libraryFilterEmptyTitle,
    body: l10n.libraryFilterEmptyBody,
  ),
};

/// How many shots a day has and where they are stored: `8 · SD`.
String daySummary(BuildContext context, List<Shot> shots) {
  final storages = {for (final s in shots) storageLabel(context, s.storage)}
    ..remove(null);
  return [
    formatCount(context, shots.length),
    if (storages.isNotEmpty) storages.join(' + '),
  ].join(' · ');
}

/// What a thumbnail says of [shot]: a movie's length once known, or the
/// format.
String shotTag(BuildContext context, Shot shot, Duration? duration) =>
    switch (shot.format) {
      ShotFormat.video when duration != null => formatDuration(
        context,
        duration,
      ),
      ShotFormat.video => context.l10n.libraryTagMovie,
      final f => formatLabel(context, f),
    };
