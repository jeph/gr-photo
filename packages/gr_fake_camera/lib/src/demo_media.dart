import 'dart:typed_data';

import 'package:gr_fake_camera/src/config.dart';
import 'package:gr_protocol/gr_protocol.dart';

/// Length of the demo's `clip.mov`, which every movie of [demoMedia] plays.
const demoClipLength = Duration(seconds: 3);

/// The demo's pictures over [load], which returns the bytes of a file of
/// `app/assets/demo`. Each file is loaded once.
///
/// Twelve scenes (nine landscape, three portrait), each as a ~160 px
/// thumbnail, a ~1280 px view and a ~2000 px full JPEG, plus one movie.
/// Both halves of a RAW+JPEG pair map to the same scene.
///
/// Portrait scenes are stored as a GR stores them (see
/// [FakePhoto.orientation]): landscape pixels, with the Orientation tag
/// only in the full JPEG. `tall01` and `tall02` are held for orientation 6,
/// `tall03` for orientation 8.
FakeMediaSource demoMedia(Future<Uint8List> Function(String name) load) {
  final loaded = <String, Future<Uint8List>>{};
  Future<Uint8List> file(String name) => loaded[name] ??= load(name);

  return (photo, size) {
    final variant = switch (size) {
      GrImageSize.thumb => 'thumb',
      GrImageSize.full => 'full',
      GrImageSize.view || GrImageSize.xs => 'view',
    };
    if (photo.isVideo) {
      return file(variant == 'full' ? 'clip.mov' : 'clip_$variant.jpg');
    }
    final number =
        int.tryParse(photo.baseName.replaceAll(RegExp(r'\D'), '')) ?? 0;
    final scene = switch (photo.orientation) {
      6 => 'tall${(number % 2 + 1).toString().padLeft(2, '0')}',
      8 => 'tall03',
      _ => 'land${(number % 9 + 1).toString().padLeft(2, '0')}',
    };
    // A DNG's full download is its scene's JPEG bytes: a real DNG is a
    // 20+ MB raw file that no bundled asset should stand in for.
    return file('${scene}_$variant.jpg');
  };
}
