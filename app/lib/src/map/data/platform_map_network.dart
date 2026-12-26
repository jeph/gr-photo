import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:grphoto/src/map/domain/map_network.dart';

/// [MapNetwork] over the `io.jeph.grphoto/map` method channel.
///
/// On Android all of GR Photo's traffic goes to the camera's Wi-Fi while
/// one is joined, where no tile is to be had: the app's native side
/// (`MapNetwork.kt`) gives MapLibre a client of its own for the phone's
/// default network. iOS needs nothing \[inferred\]: it sends only what is
/// addressed to the camera's network over it
/// (research/protocol/connection-lifecycle.md §9, "What GR Photo does").
final class PlatformMapNetwork implements MapNetwork {
  const new({this._channel = const MethodChannel('io.jeph.grphoto/map')});

  final MethodChannel _channel;

  @override
  Future<void> useInternet() async {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _channel.invokeMethod<void>('useInternet');
    } on PlatformException catch (e) {
      debugPrint('The map keeps the default network: ${e.code}');
    } on MissingPluginException {
      // No native side: a test.
    }
  }
}
