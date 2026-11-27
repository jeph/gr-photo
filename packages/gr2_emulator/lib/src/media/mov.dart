import 'dart:typed_data';

import 'package:gr2_emulator/src/media/byte_source.dart';
import 'package:gr2_emulator/src/media/media_result.dart';
import 'package:gr2_emulator/src/media/movie_clip.dart';

/// The most user data the loader takes from a movie (`FUN_a02b7d78` at
/// `0xa02b827c`-`0xa02b8286`): the size `FUN_a00dfdac` gives for buffer
/// type 0x23 (descriptor `0xa011264c` of the table at `0xa0112048`). It
/// is only a bound: the data is read into a type-0x43 buffer of 0x28000
/// bytes (descriptor `0xa0112bf8`, taken at `0xa02b828c`). What the
/// camera does with user data longer than that but within this bound is
/// \[unknown\].
const int movieUserDataLimit = 0x40000;

/// The longest `view` JPEG a movie made by [movieWithView] can carry and
/// [locateMovView] still find: [movieUserDataLimit] less the eight header
/// bytes of the `RTHU` atom.
const int movieViewRoom = movieUserDataLimit - 8;

const int _moov = 0x6D6F6F76;
const int _udta = 0x75647461;
const int _rthu = 0x52544855;

/// [movieClip] with a `moov/udta/RTHU` atom holding [view], the JPEG
/// that `size=view` sends for a movie.
///
/// The atom goes at the end of `moov`, the clip's last atom, so only the
/// size of `moov` changes; the chunk offsets into `mdat`, which precedes
/// it, stay valid. The length does not depend on anything but [view].
Uint8List movieWithView(Uint8List view) {
  final clip = movieClip;
  final moov = _find(MemoryByteSource(clip), 0, clip.length, _moov);
  if (moov == null || moov.offset + moov.size != clip.length) {
    throw StateError('the movie clip does not end with moov');
  }
  final userData = 16 + view.length;
  final out = Uint8List(clip.length + userData)
    ..setAll(0, clip)
    ..setAll(clip.length + 16, view);
  ByteData.sublistView(out)
    ..setUint32(moov.offset, moov.size + userData)
    ..setUint32(clip.length, userData)
    ..setUint32(clip.length + 4, _udta)
    ..setUint32(clip.length + 8, 8 + view.length)
    ..setUint32(clip.length + 12, _rthu);
  return out;
}

/// The header of the atom at [offset], which must end by [end]: its size
/// (to [end] for a stored size of 0) and its type. Null where the walk
/// ends: fewer than eight bytes left or readable, the 64-bit size marker
/// 1, a size below 8 or one past [end]. The firmware's open rejects the
/// whole movie at a 64-bit top-level atom or `moov` child, or at 1 to 7
/// bytes left after the last top-level atom (`FUN_a0332c70`); the
/// emulator only ends its walk there, so an atom before them is still
/// found \[design\].
({int size, int type})? _header(ByteSource source, int offset, int end) {
  if (end - offset < 8) return null;
  final bytes = source.read(offset, 8);
  if (bytes.length < 8) return null;
  final data = ByteData.sublistView(bytes);
  final stored = data.getUint32(0);
  final size = stored == 0 ? end - offset : stored;
  if (stored == 1 || size < 8 || size > end - offset) return null;
  return (size: size, type: data.getUint32(4));
}

/// The first atom of [type] among the atoms from [start] to [end]. Each
/// step moves at least eight bytes, so the walk ends.
({int offset, int size})? _find(
  ByteSource source,
  int start,
  int end,
  int type,
) {
  var at = start;
  while (true) {
    final atom = _header(source, at, end);
    if (atom == null) return null;
    if (atom.type == type) return (offset: at, size: atom.size);
    at += atom.size;
  }
}

/// Where the `view` image of the movie [source] lies, as the loader's
/// `LoadMOVView` finds it (research/protocol/gr2-http-api.md §6.3;
/// `FUN_a02b7d78`, `FUN_a031e060`, `FUN_a031e08a`).
///
/// The walk takes the first `moov` among the top-level atoms and the
/// first `udta` among its children: the movie's user data. The loader
/// reads that data, at most [movieUserDataLimit] bytes, and wants its
/// first atom to be `RTHU`; what it sends is that atom without its eight
/// header bytes.
///
/// Failures, all answered with the 404 page: no `moov`
/// ([MediaFailure.movie]), no user data, user data over the limit,
/// another first atom, an `RTHU` atom whose size does not fit the user
/// data ([MediaFailure.movie]) and an `RTHU` atom of exactly eight bytes.
/// A storage error is [MediaFailure.readFailed].
///
/// \[design\] The firmware first opens and demultiplexes the movie
/// (`FUN_a032849c`, `FUN_a031e70e`) and refuses files it does not
/// accept: a first atom other than `ftyp` (`FUN_a03238fc` finds no file
/// type), or tracks, codecs or tables it does not take
/// (research/protocol/gr2-http-api.md §6.3). This walk models none of
/// that admission, so a movie without a leading `ftyp` still yields its
/// `RTHU` image here. Files the camera made pass it, so the answer for
/// them is the same.
MediaResult<ByteSpan> locateMovView(ByteSource source) {
  try {
    return _locate(source);
  } on ByteSourceException {
    return const MediaFailed(MediaFailure.readFailed);
  }
}

MediaResult<ByteSpan> _locate(ByteSource source) {
  final moov = _find(source, 0, source.length, _moov);
  if (moov == null) return const MediaFailed(MediaFailure.movie);
  final userData = _find(
    source,
    moov.offset + 8,
    moov.offset + moov.size,
    _udta,
  );
  if (userData == null) return const MediaFailed(MediaFailure.noUserData);
  final dataAt = userData.offset + 8;
  final dataSize = userData.size - 8;
  if (dataSize > movieUserDataLimit) {
    return const MediaFailed(MediaFailure.userDataTooLarge);
  }
  if (dataSize < 8) return const MediaFailed(MediaFailure.notRthu);
  final head = source.read(dataAt, 8);
  if (head.length < 8) throw const ByteSourceException('short user data');
  final data = ByteData.sublistView(head);
  if (data.getUint32(4) != _rthu) {
    return const MediaFailed(MediaFailure.notRthu);
  }
  final size = data.getUint32(0);
  if (size < 8 || size > dataSize) return const MediaFailed(MediaFailure.movie);
  if (size == 8) return const MediaFailed(MediaFailure.emptyMovieView);
  return MediaFound(ByteSpan(dataAt + 8, size - 8));
}
