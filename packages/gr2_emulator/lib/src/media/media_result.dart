/// What the HTTP side does with a loader result
/// (research/protocol/gr2-http-api.md §6.4; `FUN_a02b7d78`, `FUN_a02b57ee`).
enum LoaderOutcome {
  /// The loader returned 1 or 2 with a positive byte count: the bytes are
  /// sent.
  data,

  /// The loader returned -2, or reported 0 bytes loaded: the daemon's 404
  /// HTML page.
  notFoundPage,

  /// The loader returned -1: the connection is closed with nothing sent.
  connectionClosed,
}

/// Why an extractor found nothing, with the firmware's outcome for it.
///
/// The firmware has two failures only, -2 and -1; the finer reasons are
/// \[design\], for tests and logs.
enum MediaFailure {
  /// The format has no such loader mode (`FUN_a02b7d78`).
  unsupportedPart(LoaderOutcome.notFoundPage),

  /// The header could not be read (`FUN_a02b22e8` returned 0).
  readFailed(LoaderOutcome.connectionClosed),

  /// Not a camera JPEG: no SOI, no APP1 right after it, no `Exif\0`, or a
  /// TIFF header that is not `MM`/`II` + 42 with a first IFD at most
  /// 0x10000 away (`FUN_a030fc88`, `FUN_a0318eaa`).
  notExifJpeg(LoaderOutcome.notFoundPage),

  /// The walk over the segments after APP1 failed: a segment that does not
  /// start with 0xFF, more than ten segments before an APP2 or a DQT, or
  /// an `MPF\0` APP2 with a bad header (`FUN_a030fc88`).
  segmentWalk(LoaderOutcome.notFoundPage),

  /// Not a TIFF file (`FUN_a0311f36`).
  notTiff(LoaderOutcome.notFoundPage),

  /// An IFD the firmware needs is missing, out of reach or has more than
  /// 100 entries. Checked IFD1/tag-followed pointers must be 1..0xFFFF;
  /// IFD0 may be at 0x10000, and the Ricoh maker-note IFD is at the checked
  /// pointer + 8 without rechecking the sum (`FUN_a030fdca`, `FUN_a0311f58`,
  /// `FUN_a0318d4c`, `FUN_a0318eaa`, `FUN_a0318e9a`).
  ifd(LoaderOutcome.notFoundPage),

  /// The requested part has length 0, so the loader reads 0 bytes and
  /// reports a read failure: a JPEG without MPF data or with a maker note
  /// that is not the camera's asked for `view`, a JPEG without thumbnail
  /// tags asked for `thumb`, a DNG without preview strip (`FUN_a02b7d78`).
  empty(LoaderOutcome.connectionClosed),

  /// The movie has no `moov` atom, which the firmware's demultiplexer
  /// refuses (`FUN_a031e70e`; its other checks are not modelled
  /// \[design\]), or an `RTHU` atom whose size is below 8 or past the end
  /// of the user data \[design\].
  movie(LoaderOutcome.notFoundPage),

  /// The movie has no user data atom in `moov` (`FUN_a031e060`).
  noUserData(LoaderOutcome.notFoundPage),

  /// The movie's user data is longer than 262144 bytes, the bound the
  /// loader checks (`FUN_a02b7d78`; `movieUserDataLimit` in `mov.dart`).
  userDataTooLarge(LoaderOutcome.notFoundPage),

  /// The first atom of the movie's user data is not `RTHU`
  /// (`FUN_a02b7d78`).
  notRthu(LoaderOutcome.notFoundPage),

  /// The `RTHU` atom has no payload: the loader succeeds with 0 bytes
  /// loaded, which `FUN_a02b57ee` answers with the 404 page.
  emptyMovieView(LoaderOutcome.notFoundPage);

  new(this.outcome);

  /// What the camera does on the connection.
  final LoaderOutcome outcome;
}

/// The result of an extractor: a value or a [MediaFailure].
sealed class MediaResult<T> {
  const new();

  /// What the camera does on the connection for this result.
  LoaderOutcome get outcome;

  /// The value, or null on failure.
  T? get valueOrNull;

  /// The failure, or null on success.
  MediaFailure? get failureOrNull;
}

/// A successful [MediaResult].
final class MediaFound<T> extends MediaResult<T> {
  /// Wraps [value].
  const new(this.value);

  /// What was found.
  final T value;

  @override
  LoaderOutcome get outcome => LoaderOutcome.data;

  @override
  T? get valueOrNull => value;

  @override
  MediaFailure? get failureOrNull => null;

  @override
  String toString() => 'MediaFound($value)';
}

/// A failed [MediaResult].
final class MediaFailed<T> extends MediaResult<T> {
  /// Wraps [failure].
  const new(this.failure);

  /// Why nothing was found.
  final MediaFailure failure;

  @override
  LoaderOutcome get outcome => failure.outcome;

  @override
  T? get valueOrNull => null;

  @override
  MediaFailure? get failureOrNull => failure;

  @override
  String toString() => 'MediaFailed(${failure.name})';
}

/// A run of bytes inside a file: where the loader starts reading
/// (`imageProp+0x54` is added to it per chunk) and the `Content-Length`
/// it announces (`imageProp+0x50`).
///
/// The firmware never compares either number with the file's size. What a
/// camera sends when the run reaches past the end of the file is
/// \[unknown\].
final class ByteSpan {
  /// Creates the span.
  const new(this.offset, this.length);

  /// File offset of the first byte.
  final int offset;

  /// Number of bytes, at least 1.
  final int length;

  /// File offset after the last byte.
  int get end => offset + length;

  @override
  String toString() => 'ByteSpan($offset, $length)';
}
