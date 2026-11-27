import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:gr2_emulator/src/camera/options.dart';
import 'package:gr2_emulator/src/emulator.dart';
import 'package:gr2_emulator/src/httpd/httpd_options.dart';
import 'package:gr2_emulator/src/media/exif.dart';
import 'package:gr2_emulator/src/media/generator.dart';
import 'package:gr2_emulator/src/media/jpeg_encoder.dart';
import 'package:gr2_emulator/src/media/media_options.dart';
import 'package:gr2_emulator/src/media/mov.dart';
import 'package:gr2_emulator/src/webapi/web_api_options.dart';
import 'package:gr2_emulator/src/wire/wire_options.dart';

/// Arguments of the standalone test tool, never of GR Photo.
ArgParser gr2ArgumentParser() => ArgParser()
  ..addFlag('help', abbr: 'h', negatable: false, help: 'Show usage.')
  ..addOption('bind', defaultsTo: '127.0.0.1', help: 'Camera bind address.')
  ..addOption(
    'port',
    defaultsTo: '8080',
    help: 'Camera HTTP port; 0 chooses one.',
  )
  ..addOption('control-bind', defaultsTo: '127.0.0.1', help: 'Control address.')
  ..addOption('control-port', defaultsTo: '8081', help: 'Testing control port.')
  ..addOption('start', defaultsTo: 'wifi', allowed: ['off', 'on', 'wifi'])
  ..addOption(
    'dcim',
    help:
        'DCIM folder to serve, read and never written; prints one line per '
        'file served with fallbacks. Captures stay in memory.',
  )
  ..addOption(
    'pictures',
    defaultsTo: '8',
    help: 'Generated DCF object count when --dcim is absent.',
  )
  ..addOption(
    'mac',
    defaultsTo: '00:00:5E:00:53:01',
    help: 'Synthetic camera MAC.',
  )
  ..addOption('serial', defaultsTo: '01234567', help: 'Eight decimal digits.')
  ..addOption('firmware', defaultsTo: '3.00', help: 'Major.minor hex bytes.')
  ..addOption(
    'config',
    help: 'JSON camera/httpd/media/webApi policy and timing options.',
  )
  ..addFlag(
    'strict-host',
    negatable: false,
    help: 'Require the firmware Host prefix $cameraHostName.',
  )
  ..addFlag(
    'manual-stations',
    negatable: false,
    help: 'Require a control-port station-join before HTTP starts.',
  )
  ..addFlag('quiet', negatable: false, help: 'Suppress request/event logging.');

/// Validated CLI values; the configuration keys are described in
/// `research/protocol/gr2-emulator.md` §3.
final class Gr2CommandConfiguration {
  /// Loads the optional JSON file and applies explicit CLI identity settings.
  factory fromArguments(ArgResults args) {
    if (args.rest.isNotEmpty) {
      throw const FormatException('unexpected positional arguments');
    }
    final configPath = args.option('config');
    final root = _Options(
      configPath == null
          ? <String, Object?>{}
          : jsonDecode(File(configPath).readAsStringSync()),
      'config',
    );
    final camera = _cameraOptions(root.section('camera'));
    final httpd = _httpdOptions(
      root.section('httpd'),
      args.flag('strict-host'),
    );
    final media = _mediaOptions(root.section('media'));
    final webApi = _webApiOptions(root.section('webApi'), media);
    root.finish();
    final macText = args.option('mac')!;
    if (!RegExp(r'^(?:[0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}$').hasMatch(macText)) {
      throw const FormatException('mac must be six colon-separated hex bytes');
    }
    final serial = args.option('serial')!;
    if (!RegExp(r'^\d{8}$').hasMatch(serial)) {
      throw const FormatException('serial must contain eight decimal digits');
    }
    final firmware = args.option('firmware')!;
    if (!RegExp(r'^[0-9A-Fa-f]{1,2}\.[0-9A-Fa-f]{1,2}$').hasMatch(firmware)) {
      throw const FormatException('firmware must contain two hex bytes, M.mm');
    }
    final version = firmware.split('.');
    final bind = _numericAddress(args, 'bind');
    final controlBind = _numericAddress(args, 'control-bind');
    final dcim = args.option('dcim');
    if (dcim != null && args.wasParsed('pictures')) {
      throw const FormatException('--pictures and --dcim exclude each other');
    }
    return Gr2CommandConfiguration._(
      Gr2EmulatorOptions(
        bind: bind,
        port: _argumentInt(args, 'port', max: 65535),
        initialState: Gr2InitialState.values.byName(args.option('start')!),
        automaticStation: !args.flag('manual-stations'),
        macAddress: macText
            .split(':')
            .map((v) => int.parse(v, radix: 16))
            .toList(),
        serialNumber: int.parse(serial, radix: 16),
        firmwareVersion:
            int.parse(version[0], radix: 16) << 24 |
            int.parse(version[1], radix: 16) << 16,
        generatedPictures: _argumentInt(args, 'pictures', max: 100000),
        dcimPath: dcim,
        camera: camera,
        httpd: httpd,
        media: media,
        webApi: webApi,
      ),
      controlBind,
      _argumentInt(args, 'control-port', max: 65535),
      args.flag('quiet'),
    );
  }

  const new _(this.emulator, this.controlBind, this.controlPort, this.quiet);

  /// Emulator identity, fixture and policy choices.
  final Gr2EmulatorOptions emulator;

  /// Testing control bind address; independent of camera network exposure.
  final String controlBind;

  /// Testing control port.
  final int controlPort;

  /// Whether request and camera event logs are suppressed.
  final bool quiet;
}

int _argumentInt(ArgResults args, String key, {required int max}) {
  final value = int.tryParse(args.option(key)!);
  if (value == null || value < 0 || value > max) {
    throw FormatException('$key must be an integer in 0..$max');
  }
  return value;
}

/// The camera and control listeners bind without a host name lookup.
String _numericAddress(ArgResults args, String key) {
  final value = args.option(key)!;
  if (InternetAddress.tryParse(value) == null) {
    throw FormatException('$key must be a numeric IPv4 or IPv6 address');
  }
  return value;
}

CameraOptions _cameraOptions(_Options values) {
  const d = CameraOptions();
  final result = CameraOptions(
    focusDuration: values.duration('focusDurationMs', d.focusDuration),
    shutterLag: values.duration('shutterLagMs', d.shutterLag),
    exposureDuration: values.duration('exposureDurationMs', d.exposureDuration),
    storeDuration: values.duration('storeDurationMs', d.storeDuration),
    releaseOnFocusFailure: values.boolean(
      'releaseOnFocusFailure',
      fallback: d.releaseOnFocusFailure,
    ),
    releaseCommandFocuses: values.boolean(
      'releaseCommandFocuses',
      fallback: d.releaseCommandFocuses,
    ),
    focusLockHold: values.optionalDuration('focusLockHoldMs', d.focusLockHold),
    continuousInterval: values.duration(
      'continuousIntervalMs',
      d.continuousInterval,
      min: 1,
    ),
    movieScreenIsMovieMode: values.boolean(
      'movieScreenIsMovieMode',
      fallback: d.movieScreenIsMovieMode,
    ),
    releaseWhileRecordingStops: values.boolean(
      'releaseWhileRecordingStops',
      fallback: d.releaseWhileRecordingStops,
    ),
    storageEventPerFile: values.boolean(
      'storageEventPerFile',
      fallback: d.storageEventPerFile,
    ),
    meteredAv: values.integer('meteredAv', d.meteredAv),
    meteredTv: values.integer('meteredTv', d.meteredTv, min: -10000),
    mountDuration: values.duration('mountDurationMs', d.mountDuration),
    jpegFrameBytes: values.integer('jpegFrameBytes', d.jpegFrameBytes, min: 1),
    dngFrameBytes: values.integer('dngFrameBytes', d.dngFrameBytes, min: 1),
    movieBytesPerSecond: values.integer(
      'movieBytesPerSecond',
      d.movieBytesPerSecond,
      min: 1,
    ),
    accessPointStartDuration: values.duration(
      'accessPointStartDurationMs',
      d.accessPointStartDuration,
    ),
    accessPointStopDuration: values.duration(
      'accessPointStopDurationMs',
      d.accessPointStopDuration,
    ),
  );
  values.finish();
  return result;
}

Gr2HttpdOptions _httpdOptions(_Options values, bool strictHost) {
  const d = Gr2HttpdOptions();
  final configured = values.stringsOrNull(
    'acceptedHosts',
    fallback: const Gr2EmulatorOptions().httpd.acceptedHosts,
  );
  // Gr2HttpdOptions.acceptedHosts names are lower case; an empty one is
  // an error for Gr2Httpd and is refused here first.
  if (configured != null && configured.any((host) => host.isEmpty)) {
    throw FormatException('${values.path}.acceptedHosts has an empty name');
  }
  final hosts = configured?.map((host) => host.toLowerCase()).toList();
  final result = Gr2HttpdOptions(
    maxConnections: values.integer('maxConnections', d.maxConnections, min: 1),
    backlog: values.integer('backlog', d.backlog, min: 1),
    requestBufferSize: values.integer(
      'requestBufferSize',
      d.requestBufferSize,
      min: 1,
    ),
    maxValueLength: values.integer('maxValueLength', d.maxValueLength, min: 1),
    maxBodyLength: values.integer('maxBodyLength', d.maxBodyLength),
    maxApiUriLength: values.integer(
      'maxApiUriLength',
      d.maxApiUriLength,
      min: 1,
    ),
    maxPathLength: values.integer('maxPathLength', d.maxPathLength, min: 1),
    firstByteTimeout: values.duration('firstByteTimeoutMs', d.firstByteTimeout),
    idleTimeout: values.duration('idleTimeoutMs', d.idleTimeout),
    busyTimeout: values.duration('busyTimeoutMs', d.busyTimeout),
    clockTick: values.duration('clockTickMs', d.clockTick, min: 1),
    mediaPieceSize: values.integer('mediaPieceSize', d.mediaPieceSize, min: 1),
    acceptedHosts: strictHost ? const [cameraHostName] : hosts,
    whenFull: values.enumeration('whenFull', d.whenFull, WhenFull.values),
    stalledSendTimeout: values.optionalDuration(
      'stalledSendTimeoutMs',
      d.stalledSendTimeout,
    ),
    closeLinger: values.duration('closeLingerMs', d.closeLinger),
  );
  values.finish();
  return result;
}

/// \[design\] Generated picture edges stay within libjpeg/TurboJPEG's
/// 65500-pixel decoding limit, not just SOF0's 16-bit field range
/// (research/protocol/gr2-emulator.md §3).
const _maxEdge = 65500;

MediaOptions _mediaOptions(_Options values) {
  const d = MediaOptions();
  int edge(String key, int fallback) =>
      values.integer(key, fallback, min: 16, max: _maxEdge);
  final result = MediaOptions(
    viewLongEdge: edge('viewLongEdge', d.viewLongEdge),
    dngPreviewLongEdge: edge('dngPreviewLongEdge', d.dngPreviewLongEdge),
    movieViewLongEdge: edge('movieViewLongEdge', d.movieViewLongEdge),
    thumbnailWidth: edge('thumbnailWidth', d.thumbnailWidth),
    thumbnailHeight: edge('thumbnailHeight', d.thumbnailHeight),
    quality: values.integer('quality', d.quality, min: 1, max: 100),
    subsampling: values.enumeration(
      'subsampling',
      d.subsampling,
      JpegSubsampling.values,
    ),
    fullSizeDivisor: values.integer(
      'fullSizeDivisor',
      d.fullSizeDivisor,
      min: 1,
    ),
  );
  values.finish();
  _checkThumbnail(result, values.path);
  _checkMovieView(result, values.path);
  return result;
}

/// Refuses a thumbnail setting whose thumbnail cannot fit the EXIF APP1
/// segment, whose length field has 16 bits (research/protocol/
/// gr2-http-api.md §6.3): the thumbnail of the first generated picture,
/// `R0010001.JPG`, against the room left with a GPS position, the largest
/// IFDs a generated JPEG has. Other names draw other glyphs; a
/// thumbnail that then does not fit is left out (`generateJpegFile`).
void _checkThumbnail(MediaOptions media, String path) {
  final room = exifThumbnailRoom(
    ExifFields(
      width: 4928,
      height: 3264,
      dateTime: DateTime(2020),
      position: const ExifPosition(-89.5, -179.5),
    ),
  );
  // A thumbnail this large is refused before it is drawn.
  final least = leastJpegBytes(media.thumbnailWidth, media.thumbnailHeight);
  final bytes = least > room
      ? null
      : generateThumbnail('R0010001.JPG', media).length;
  if (bytes != null && bytes <= room) return;
  throw FormatException(
    '$path: a ${media.thumbnailWidth}x${media.thumbnailHeight} thumbnail '
    'at quality ${media.quality} (${media.subsampling.name}) takes '
    '${bytes ?? 'at least $least'} bytes; the EXIF APP1 segment leaves '
    'room for $room',
  );
}

/// Refuses a `movieViewLongEdge` whose movie still cannot fit the user
/// data the loader reads ([movieViewRoom]; research/protocol/
/// gr2-http-api.md §6.3): the still of the first generated movie,
/// `R0010002.MOV`, in the 4:3 shape of a 640x480 movie, the largest still
/// a movie size gives. Other names draw other glyphs; a still that then
/// does not fit is drawn smaller (`generateMovFile`).
void _checkMovieView(MediaOptions media, String path) {
  final (width, height) = fitLongEdge(media.movieViewLongEdge, 640, 480);
  // A still this large is refused before it is drawn.
  final least = leastJpegBytes(width, height);
  final bytes = least > movieViewRoom
      ? null
      : generateViewJpeg(
          fileName: 'R0010002.MOV',
          longEdge: media.movieViewLongEdge,
          width: 640,
          height: 480,
          options: media,
        ).length;
  if (bytes != null && bytes <= movieViewRoom) return;
  throw FormatException(
    '$path: a ${width}x$height movie view at quality ${media.quality} '
    '(${media.subsampling.name}) takes ${bytes ?? 'at least $least'} bytes; '
    'the movie user data leaves room for $movieViewRoom',
  );
}

WebApiOptions _webApiOptions(_Options values, MediaOptions media) {
  const d = WebApiOptions();
  final wire = values.section('wire');
  final wireOptions = WireOptions(
    infoTvKeepsMinusSign: wire.boolean(
      'infoTvKeepsMinusSign',
      fallback: d.wire.infoTvKeepsMinusSign,
    ),
  );
  wire.finish();
  final result = WebApiOptions(
    liveViewWidth: values.integer(
      'liveViewWidth',
      d.liveViewWidth,
      min: 1,
      max: _maxEdge,
    ),
    liveViewHeight: values.integer(
      'liveViewHeight',
      d.liveViewHeight,
      min: 1,
      max: _maxEdge,
    ),
    framePeriod: values.duration('framePeriodMs', d.framePeriod),
    liveViewFrames: values.boolean(
      'liveViewFrames',
      fallback: d.liveViewFrames,
    ),
    liveViewFrameLimit: values.optionalInteger('liveViewFrameLimit'),
    finishAnswerBeforePowerOff: values.boolean(
      'finishAnswerBeforePowerOff',
      fallback: d.finishAnswerBeforePowerOff,
    ),
    media: media,
    wire: wireOptions,
  );
  values.finish();
  return result;
}

final class _Options {
  new(Object? value, this.path) {
    if (value is! Map<String, dynamic>) {
      throw FormatException('$path must be an object');
    }
    _values = Map<String, Object?>.of(value);
  }

  final String path;
  late final Map<String, Object?> _values;

  /// Every integer value fits a signed 32-bit word, so no duration or
  /// limit wraps or turns negative.
  static const _maxInteger = 0x7fffffff;

  _Options section(String key) => _Options(
    _values.containsKey(key) ? _values.remove(key) : <String, Object?>{},
    '$path.$key',
  );

  /// The value of [key], or [fallback] when the key is absent. A present
  /// JSON `null` is returned as null, so it fails every type test.
  Object? _take(String key, Object fallback) =>
      _values.containsKey(key) ? _values.remove(key) : fallback;

  bool boolean(String key, {required bool fallback}) {
    final value = _take(key, fallback);
    if (value is bool) return value;
    throw FormatException('$path.$key must be boolean');
  }

  int integer(String key, int fallback, {int min = 0, int max = _maxInteger}) {
    final value = _take(key, fallback);
    if (value is int && value >= min && value <= max) return value;
    throw FormatException('$path.$key must be an integer in $min..$max');
  }

  int? optionalInteger(String key) {
    if (!_values.containsKey(key)) return null;
    if (_values[key] == null) {
      _values.remove(key);
      return null;
    }
    return integer(key, 0);
  }

  Duration duration(String key, Duration fallback, {int min = 0}) =>
      _values.containsKey(key)
      ? Duration(milliseconds: integer(key, 0, min: min))
      : fallback;

  Duration? optionalDuration(String key, Duration? fallback) {
    if (!_values.containsKey(key)) return fallback;
    if (_values[key] == null) {
      _values.remove(key);
      return null;
    }
    return duration(key, Duration.zero);
  }

  T enumeration<T extends Enum>(String key, T fallback, List<T> allowed) {
    final value = _take(key, fallback.name);
    for (final candidate in allowed) {
      if (candidate.name == value) return candidate;
    }
    throw FormatException(
      '$path.$key must be one of '
      '${allowed.map((value) => value.name).join(', ')}',
    );
  }

  List<String>? stringsOrNull(String key, {List<String>? fallback}) {
    if (!_values.containsKey(key)) return fallback;
    final value = _values.remove(key);
    if (value == null) return null;
    if (value is List && value.every((element) => element is String)) {
      return value.cast<String>();
    }
    throw FormatException('$path.$key must be a string array or null');
  }

  void finish() {
    if (_values.isNotEmpty) {
      throw FormatException(
        'unknown $path options: ${_values.keys.join(', ')}',
      );
    }
  }
}
