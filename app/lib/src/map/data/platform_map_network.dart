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
/// To the map's server every platform gives only the name GR Photo, as the
/// privacy policy says.
final class PlatformMapNetwork implements MapNetwork {
  const new({this._channel = const MethodChannel('io.jeph.grphoto/map')});

  static const _userAgent = 'GR Photo';

  final MethodChannel _channel;

  @override
  Future<void> useInternet() async {
    MapLibreNetwork.userAgent = _userAgent;
    if (defaultTargetPlatform == TargetPlatform.macOS) return;
    MapLibreNetwork.resourceProvider ??= ResourceProvider(
      routes: const [ResourceRoute(urlPrefix: 'https://')],
      callback: (request) => _fetch(request.url),
    );
  }

  Future<ResourceResponse> _fetch(String url) async {
    try {
      final bytes = await _channel.invokeMethod<Uint8List>('fetch', {
        'url': url,
        'userAgent': _userAgent,
      });
      return bytes == null ? const .notFound() : .bytes(bytes);
    } on PlatformException catch (e) {
      debugPrint('Fetching the map failed: ${e.message}');
      return .error(e.message ?? e.code);
    }
  }
}
