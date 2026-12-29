import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:grphoto/src/map/domain/map_network.dart';
import 'package:maplibre/maplibre.dart';

/// [MapNetwork] over the `io.jeph.grphoto/map` method channel.
///
/// On a phone the native side fetches what the map asks for, because
/// MapLibre's own requests could end up on the camera's Wi-Fi, where no tile
/// is to be had. On Android all of GR Photo's traffic goes there while it is
/// joined, so `MapNetwork.kt` uses the phone's default network. On iOS
/// `MapPlugin.swift` leaves the choice of network to the system \[inferred\]
/// (research/protocol/connection-lifecycle.md §9, "What GR Photo does"). A
/// Mac has no such second connection.
///
/// MapLibre never asks again for what a [ResourceProvider] failed to give,
/// so a request that a better connection could still answer is tried again
/// here for as long as the map wants it.
///
/// To the map's server every platform gives only the name GR Photo, as the
/// privacy policy says.
final class PlatformMapNetwork implements MapNetwork {
  const new({
    this._channel = const MethodChannel('io.jeph.grphoto/map'),
    this._retryDelays = const [
      Duration(seconds: 1),
      Duration(seconds: 2),
      Duration(seconds: 4),
      Duration(seconds: 8),
      Duration(seconds: 15),
      Duration(seconds: 30),
    ],
  });

  static const _userAgent = 'GR Photo';

  final MethodChannel _channel;

  /// The waits between tries; the last one goes for every later try.
  final List<Duration> _retryDelays;

  @override
  Future<void> useInternet() async {
    MapLibreNetwork.userAgent = _userAgent;
    if (defaultTargetPlatform == TargetPlatform.macOS) return;
    MapLibreNetwork.resourceProvider ??= ResourceProvider(
      routes: const [ResourceRoute(urlPrefix: 'https://')],
      callback: _provide,
    );
  }

  Future<ResourceResponse> _provide(ResourceRequest request) async {
    for (var failures = 0; ; failures++) {
      try {
        final bytes = await _channel.invokeMethod<Uint8List>('fetch', {
          'url': request.url,
          'userAgent': _userAgent,
        });
        return bytes == null ? const .notFound() : .bytes(bytes);
      } on PlatformException catch (e) {
        debugPrint('Fetching the map failed: ${e.message}');
        final failed = ResourceResponse.error(e.message ?? e.code);
        if (!_mayPass(e)) return failed;
        final last = _retryDelays.length - 1;
        await _wait(_retryDelays[failures.clamp(0, last)], request.cancelled);
        if (request.isCancelled) return failed;
      }
    }
  }

  /// Whether a later try can succeed: without a connection, or while the
  /// server is busy or broken.
  static bool _mayPass(PlatformException failure) => switch (failure) {
    PlatformException(code: 'connection') => true,
    PlatformException(code: 'http', details: final int status) =>
      status == 429 || status >= 500,
    _ => false,
  };

  static Future<void> _wait(Duration delay, Future<void> cancelled) async {
    final waited = Completer<void>();
    final timer = Timer(delay, waited.complete);
    await Future.any([waited.future, cancelled]);
    timer.cancel();
  }
}
