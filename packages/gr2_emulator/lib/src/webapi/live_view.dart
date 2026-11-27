import 'dart:async';
import 'dart:typed_data';

import 'package:gr2_emulator/src/camera/camera.dart';
import 'package:gr2_emulator/src/camera/property.dart';
import 'package:gr2_emulator/src/media/jpeg_encoder.dart';
import 'package:gr2_emulator/src/media/test_card.dart';
import 'package:gr2_emulator/src/webapi/web_api_options.dart';
import 'package:gr2_emulator/src/wire/exposure_values.dart';

/// One ISP monitor consumer (`FUN_a02b5152`, `FUN_a02bf7e0`).
///
/// The synthetic test-card pixels and sensor wait are \[design\]. Frames
/// come every `max(framePeriod, 1000 / maxfps)`, `maxfps` 0 meaning no cap
/// \[design\]; the firmware's throttle formula and monitor statistics are
/// not modelled (research/protocol/gr2-http-api.md §8.5). The wait belongs
/// to the session and ends when the daemon releases the connection.
final class WebLiveViewSession {
  /// Binds a client to the current camera.
  new({
    required this.camera,
    required this.options,
    required this.nextFrameNumber,
    required this.maxfps,
  });

  /// Camera whose exposure the generated picture shows.
  final Gr2Camera camera;

  /// Synthetic monitor policy.
  final WebApiOptions options;

  /// Service-wide visible frame counter.
  final int Function() nextFrameNumber;

  /// Parsed frame-rate ceiling; zero means no cap.
  final int maxfps;

  Timer? _timer;
  Completer<bool>? _waiter;
  var _closed = false;
  var _frames = 0;

  Duration get _period {
    if (maxfps == 0) return options.framePeriod;
    final cap = Duration(microseconds: 1000000 ~/ maxfps);
    return cap > options.framePeriod ? cap : options.framePeriod;
  }

  /// Acquires the next generated JPEG, or reports ISP failure.
  Future<Uint8List?> nextFrame() async {
    if (_closed ||
        !options.liveViewFrames ||
        (options.liveViewFrameLimit != null &&
            _frames >= options.liveViewFrameLimit!)) {
      return null;
    }
    if (_frames != 0 && !await _sleep(_period)) return null;
    final properties = camera.properties;
    final aperture = avText(properties.get(Gr2Property.av));
    final shutter = tvText(properties.get(Gr2Property.tv));
    final sensitivity = svText(properties.get(Gr2Property.sv));
    final compensation = xvText(properties.get(Gr2Property.expComp));
    final raster = drawTestCard(
      width: options.liveViewWidth,
      height: options.liveViewHeight,
      lines: [
        'LIVE VIEW',
        'AV $aperture TV $shutter',
        'ISO $sensitivity EV $compensation',
      ],
      frame: nextFrameNumber(),
    );
    final bytes = encodeJpeg(
      raster,
      quality: options.media.quality,
      subsampling: options.media.subsampling,
    );
    _frames++;
    return bytes;
  }

  /// True after [duration], false when [close] comes first.
  Future<bool> _sleep(Duration duration) {
    final waiter = Completer<bool>();
    _waiter = waiter;
    _timer = Timer(duration, () {
      _timer = null;
      _waiter = null;
      waiter.complete(true);
    });
    return waiter.future;
  }

  /// Ends the session's sensor wait without awaiting its caller.
  void close() {
    _closed = true;
    _timer?.cancel();
    _timer = null;
    _waiter?.complete(false);
    _waiter = null;
  }
}
