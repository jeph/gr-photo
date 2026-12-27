import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/src/map/presentation/photo_map.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

import '../../support/test_app.dart';

void main() {
  testWidgets('on Android no map is drawn before its requests are sent over '
      "the phone's internet connection", (tester) async {
    const channel = MethodChannel('io.jeph.grphoto/map');
    final messenger = tester.binding.defaultBinaryMessenger;
    final calls = <String>[];
    final routed = Completer<void>();
    messenger.setMockMethodCallHandler(channel, (call) {
      calls.add(call.method);
      return routed.future;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final app = (await tester.runAsync(createTestApp))!;

    await app.pumpWithin(
      tester,
      const PhotoMap(place: GrPhotoLocation(35.5, 139.25), zoom: 14),
    );
    await pumpRounds(tester, 5);
    expect(calls, ['useInternet']);
    expect(find.byType(MapLibreMap), findsNothing);

    routed.complete();
    await pumpUntilFound(tester, find.byType(MapLibreMap));
    expect(calls, ['useInternet']);

    await app.dispose();
  });

  testWidgets('on macOS, which has no map view, the pin stands alone', (
    tester,
  ) async {
    // Another test's cached style never arrives in this test's zone.
    rootBundle.clear();
    final app = (await tester.runAsync(createTestApp))!;
    await app.pumpWithin(
      tester,
      const PhotoMap(place: GrPhotoLocation(35.5, 139.25), zoom: 14),
    );
    await pumpRounds(tester, 20);
    expect(find.byType(MapLibreMap), findsNothing);
    expect(tester.takeException(), isNull);

    await app.dispose();
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
}
