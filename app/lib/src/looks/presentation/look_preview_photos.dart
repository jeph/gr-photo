import 'dart:io' show File;

import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/looks/domain/looks_model.dart';
import 'package:grphoto/src/looks/domain/saved_look.dart';
import 'package:grphoto/src/looks/presentation/look_compare.dart';
import 'package:grphoto/src/shared/widgets/sample_photos.dart';
import 'package:material_ui/material_ui.dart';

/// The photos a look can be previewed on: the one it was saved from, when it
/// has one, then GR Photo's sample photos.
@immutable
final class PreviewPhotos {
  const new _(this.photos, {required this.ownFirst});

  /// Those of [saved], or of a look that is not saved yet, on [model]'s page.
  factory of(LooksModel model, SavedLook? saved) {
    final renderer = lookRendererFor(model.body);
    final own = saved == null ? null : _ownPhoto(model, saved, renderer);
    return PreviewPhotos._([
      ?own,
      for (final sample in samplePhotos)
        PreviewPhoto(
          image: _previewSized(AssetImage(sample.asset), renderer),
          rerender: LookRerender(renderer, source: sample.look),
          // A sample's own look has nothing to do with the look being
          // edited, so the comparison starts from the sample under Standard
          // instead \[design\]. The look's own photo is compared as it was
          // taken.
          before: Look.onBase(LookBase.standard),
        ),
    ], ownFirst: own != null);
  }

  final List<PreviewPhoto> photos;

  /// The first of [photos] is the look's own.
  final bool ownFirst;

  /// Which of [photos] the preview of [look] is on, how well it suits the
  /// look, and what there is to say about the preview. [picked] is the user's
  /// choice.
  ///
  /// Until the user picks, it is the look's own photo when the look it was
  /// taken with can be undone without a rougher result, and the first sample
  /// photo otherwise \[design\].
  ({int index, LookSourceFit fit, String? note}) shown(
    AppLocalizations l10n,
    Look look, {
    required int? picked,
  }) {
    final firstSample = ownFirst ? 1 : 0;
    final ownFit = ownFirst ? photos.first.rerender.fitFor(look) : null;
    final startsOnOwn =
        ownFit == LookSourceFit.good || ownFit == LookSourceFit.unknown;
    final index = picked ?? (startsOnOwn ? 0 : firstSample);
    final fit = photos[index].rerender.fitFor(look);
    final note = switch (fit) {
      // Why the editor did not start on the look's own photo.
      _ when ownFirst && picked == null && index == firstSample =>
        l10n.looksPreviewSample,
      LookSourceFit.rough => l10n.looksPreviewRough,
      LookSourceFit.unknown => l10n.looksPreviewUnknownLook,
      LookSourceFit.unusable => l10n.looksPreviewAsTaken,
      LookSourceFit.good => null,
    };
    return (index: index, fit: fit, note: note);
  }

  /// What each of [photos] is, for [PreviewPhotoSwitch.labels].
  List<String> labels(AppLocalizations l10n) => [
    if (ownFirst) l10n.looksPhotoOwn,
    for (var n = 1; n <= samplePhotos.length; n++) l10n.looksPhotoSample(n),
  ];

  static PreviewPhoto? _ownPhoto(
    LooksModel model,
    SavedLook saved,
    LookRenderer renderer,
  ) {
    final photo = model.store.photoOf(saved);
    if (photo == null) return null;
    return PreviewPhoto(
      image: _previewSized(FileImage(File(photo)), renderer),
      rerender: LookRerender(renderer, source: saved.photoLook),
      orientation: saved.photoOrientation,
    );
  }

  /// [photo] no larger than the picture [renderer]'s effects come out best
  /// on.
  static ImageProvider _previewSized(
    ImageProvider photo,
    LookRenderer renderer,
  ) => ResizeImage(
    photo,
    width: renderer.pictureLongSide,
    height: renderer.pictureLongSide,
    policy: ResizeImagePolicy.fit,
  );
}
