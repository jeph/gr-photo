import 'package:gr2_emulator/src/media/media_options.dart';
import 'package:gr2_emulator/src/wire/wire_options.dart';

/// Policies for behavior not determined by the firmware's HTTP handlers.
///
/// Parser rules are deliberately not options.
/// Sensor dimensions, availability and natural cadence are unknown on a
/// physical GR II (research/protocol/gr2-http-api.md §8.5).
final class WebApiOptions {
  /// Synthetic sensor defaults; the advertised `resoList` names 640×480.
  const new({
    this.liveViewWidth = 640,
    this.liveViewHeight = 480,
    this.framePeriod = const Duration(microseconds: 33333),
    this.liveViewFrames = true,
    this.liveViewFrameLimit,
    this.finishAnswerBeforePowerOff = true,
    this.media = const MediaOptions(),
    this.wire = const WireOptions(),
  }) : assert(liveViewWidth > 0, 'live view needs a positive width'),
       assert(liveViewHeight > 0, 'live view needs a positive height'),
       assert(
         liveViewFrameLimit == null || liveViewFrameLimit >= 0,
         'frame limit cannot be negative',
       );

  /// \[unknown\] Natural monitor JPEG width; no size check in the loader.
  final int liveViewWidth;

  /// \[unknown\] Natural monitor JPEG height.
  final int liveViewHeight;

  /// \[unknown\] Sensor cadence; `maxfps` can only lengthen it.
  final Duration framePeriod;

  /// \[unknown\] Whether the synthetic monitor supplies any image at all.
  /// False reproduces the ISP's empty-frame failure, closing the stream.
  final bool liveViewFrames;

  /// \[design\] Per-client frame count before the ISP returns an empty frame.
  /// Null generates indefinitely; zero exercises the first-frame failure.
  final int? liveViewFrameLimit;

  /// \[unknown\] Whether the OK that `device/finish` queues before posting
  /// power-off reaches the client before the connection closes. False
  /// drops the requesting connection without an answer.
  final bool finishAnswerBeforePowerOff;

  /// Synthetic JPEG generation and firmware extraction policies.
  final MediaOptions media;

  /// Unknown wire-level policy choices (not parsing relaxations).
  final WireOptions wire;
}
