import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grphoto/src/map/data/platform_map_network.dart';
import 'package:maplibre/maplibre.dart';

void main() {
  const channel = MethodChannel('io.jeph.grphoto/map');
  const tile = 'https://tiles.openfreemap.org/planet/1/0/0.pbf';
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;

  Future<ResourceResponse> ask(ResourceProvider provider) async =>
      await provider.callback(
        ResourceRequest(url: tile, kind: MapResourceKind.tile),
      );

  tearDown(() {
    MapLibreNetwork.reset();
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(channel, null);
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    test(
      "on ${platform.name} the map's tiles come from the native side",
      () async {
        debugDefaultTargetPlatformOverride = platform;
        final asked = <String>[];
        Object? arguments;
        Object? answer = Uint8List.fromList([1, 2, 3]);
        messenger.setMockMethodCallHandler(channel, (call) async {
          asked.add(call.method);
          arguments = call.arguments;
          if (answer case final PlatformException failure) throw failure;
          return answer;
        });

        await const PlatformMapNetwork().useInternet();
        final provider = MapLibreNetwork.resourceProvider!;
        expect(tile, startsWith(provider.routes.single.urlPrefix));

        expect(
          await ask(provider),
          ResourceResponse.bytes(Uint8List.fromList([1, 2, 3])),
        );
        expect(asked, ['fetch']);
        expect(arguments, {'url': tile, 'userAgent': 'GR Photo'});

        answer = null;
        expect(await ask(provider), const ResourceResponse.notFound());

        answer = PlatformException(
          code: 'http',
          message: 'HTTP 403',
          details: 403,
        );
        expect(await ask(provider), const ResourceResponse.error('HTTP 403'));
        expect(asked, hasLength(3));
      },
    );
  }

  group('a tile that could not be fetched', () {
    late int tries;
    late Object? Function() answer;

    setUp(() async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      tries = 0;
      messenger.setMockMethodCallHandler(channel, (_) async {
        tries++;
        return answer();
      });
    });

    test('is fetched again until the connection is back and the server '
        'answers', () async {
      answer = () => switch (tries) {
        1 || 2 => throw PlatformException(code: 'connection'),
        3 => throw PlatformException(code: 'http', details: 503),
        4 => throw PlatformException(code: 'http', details: 429),
        _ => Uint8List.fromList([1, 2, 3]),
      };
      await const PlatformMapNetwork(
        retryDelays: [Duration.zero, Duration(milliseconds: 1)],
      ).useInternet();
      expect(
        await ask(MapLibreNetwork.resourceProvider!),
        ResourceResponse.bytes(Uint8List.fromList([1, 2, 3])),
      );
      expect(tries, 5);
    });

    test('is not fetched again once the map no longer wants it', () async {
      answer = () => throw PlatformException(code: 'connection');
      await const PlatformMapNetwork(retryDelays: [Duration(hours: 1)])
          .useInternet();
      final cancelled = Completer<void>();
      final answered = MapLibreNetwork.resourceProvider!.callback(
        ResourceRequest(
          url: tile,
          kind: MapResourceKind.tile,
          isCancelled: () => cancelled.isCompleted,
          whenCancelled: () => cancelled.future,
        ),
      );
      await pumpEventQueue();
      expect(tries, 1);

      cancelled.complete();
      expect(await answered, isA<ResourceResponseError>());
      expect(tries, 1);
    });
  });

  test('on macOS the map fetches its tiles itself', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    await const PlatformMapNetwork().useInternet();
    expect(MapLibreNetwork.resourceProvider, isNull);
    expect(MapLibreNetwork.userAgent, 'GR Photo');
  });
}
