/// What the firmware does not fix about the camera's behaviour, as named
/// choices. Each default is what the firmware reading suggests, or a
/// plausible figure marked \[design\] where it gives nothing.
class CameraOptions {
  /// The defaults.
  const new({
    this.focusDuration = const Duration(milliseconds: 300),
    this.shutterLag = const Duration(milliseconds: 50),
    this.exposureDuration = const Duration(milliseconds: 200),
    this.storeDuration = const Duration(milliseconds: 800),
    this.releaseOnFocusFailure = true,
    this.releaseCommandFocuses = true,
    this.focusLockHold,
    this.continuousInterval = const Duration(milliseconds: 250),
    this.movieScreenIsMovieMode = false,
    this.releaseWhileRecordingStops = true,
    this.storageEventPerFile = false,
    this.meteredAv = 0x90,
    this.meteredTv = 0x120,
    this.mountDuration = const Duration(milliseconds: 500),
    this.jpegFrameBytes = 8 * 1024 * 1024,
    this.dngFrameBytes = 20 * 1024 * 1024,
    this.movieBytesPerSecond = 3 * 1024 * 1024,
    this.accessPointStartDuration = const Duration(seconds: 2),
    this.accessPointStopDuration = const Duration(milliseconds: 100),
  });

  /// How long autofocus takes before `PROPID_AF_RESULT` and
  /// `PROPID_3A_STATUS` are written (`FUN_a015e9ec(1)`). \[design\]
  final Duration focusDuration;

  /// Time from the release to `MSGID_EVT_CAPTURE_START`, when the
  /// capture status becomes 1 (`FUN_a01615cc`, `FUN_a00eae44`).
  /// \[design\]
  final Duration shutterLag;

  /// Time from `MSGID_EVT_CAPTURE_START` to
  /// `MSGID_EVT_CAPTURE_COMPLETE`, when the capture status returns to 0
  /// (`FUN_a00eaf52`). \[design\]
  final Duration exposureDuration;

  /// Time the store task takes to write one capture before it registers
  /// the file and posts the `storage` change (`FUN_a029e2d6`).
  /// \[design\]
  final Duration storeDuration;

  /// Whether a release that follows a failed autofocus still takes the
  /// picture. \[unknown\]; true is the behaviour of the shutter button
  /// \[inferred\].
  final bool releaseOnFocusFailure;

  /// Whether `MSGID_INT_RELEASE` (`af=camera`) focuses first when
  /// nothing is locked. \[unknown\]: the shooting task starts the same
  /// sequence for it as for `MSGID_INT_CAPTURE`, with one flag set
  /// (`FUN_a015b750` cases 4 and 8).
  final bool releaseCommandFocuses;

  /// Focus-lock timeout; the hardware duration is \[unknown\]. Null
  /// disables the timer, not other lock drops such as `focus/unlock`,
  /// shutter release or new focus \[design\]
  /// (research/protocol/gr2-emulator.md §3).
  final Duration? focusLockHold;

  /// Time between the frames of a continuous burst. \[design\]
  final Duration continuousInterval;

  /// Whether choosing the exposure mode `movie` already puts
  /// `PROPID_SYSTEM_MODE` at 9, as research §8 reads it ("the movie
  /// screen"). At false the mode is 9 only while a movie records, which
  /// is what `FUN_a00e4a8e` suggests: it holds the capture status at 1
  /// for the whole of mode 9. \[unknown\]
  final bool movieScreenIsMovieMode;

  /// Whether a capture or release message while a movie records stops
  /// it, as a second press of the shutter button does. \[unknown\]
  final bool releaseWhileRecordingStops;

  /// Whether a RAW+JPEG capture posts the `storage` change once per file
  /// rather than once. \[unknown\]: `FUN_a029e2d6` posts it per store
  /// completion and the database gains the second file by an update
  /// (`FUN_a02a3da4`).
  final bool storageEventPerFile;

  /// `PROPID_AV_EVAL` the meter reports at a focus lock when the
  /// exposure mode leaves the aperture to the camera. \[design\]
  final int meteredAv;

  /// `PROPID_TV_EVAL` the meter reports at a focus lock when the
  /// exposure mode leaves the shutter speed to the camera. \[design\]
  final int meteredTv;

  /// Time from a medium appearing to `PROPID_DCF_READY` = 1; the photo
  /// routes answer 406 meanwhile. \[design\]
  final Duration mountDuration;

  /// Bytes one JPEG is counted as for `PROPID_REMAINING_FRAME`.
  /// \[design\]
  final int jpegFrameBytes;

  /// Bytes one DNG is counted as. \[design\]
  final int dngFrameBytes;

  /// Bytes one second of movie is counted as. \[design\]
  final int movieBytesPerSecond;

  /// Time the access point takes to come up; the firmware's start path
  /// has no fixed wait and the driver's time is \[unknown\]
  /// (`research/protocol/gr2-connection.md` §3.3).
  final Duration accessPointStartDuration;

  /// Time the access point takes to go down. The WLAN thread sleeps 100 ms
  /// at the end of its stop path (`FUN_a0041c72`) unless the module's GPIO
  /// selector is `0x72`; which module a GR II has is \[unknown\], so the
  /// default assumes the sleep \[inferred\]
  /// (`research/protocol/gr2-connection.md` §3.3).
  final Duration accessPointStopDuration;
}
