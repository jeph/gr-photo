import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/src/map/presentation/photo_map.dart';
import 'package:maplibre/maplibre.dart';

import '../../support/test_app.dart';

void main() {
  testWidgets(
    'the map looks at the place shown, also a later one, and names '
    'whose data it is',
    (tester) async {
      // Another test's cached style never arrives in this test's zone.
      rootBundle.clear();
      final app = (await tester.runAsync(createTestApp))!;

      (double, double, double) view() {
        final camera = tester
            .widget<MapLibreMap>(find.byType(MapLibreMap))
            .camera!;
        return (camera.center.lat, camera.center.lon, camera.zoom);
      }

      await app.pumpWithin(
        tester,
        const PhotoMap(place: GrPhotoLocation(35.5, 139.25), zoom: 14),
      );
      await pumpUntilFound(tester, find.byType(MapLibreMap));
      expect(view(), (35.5, 139.25, 14.0));
      expect(find.text('© OpenMapTiles'), findsOneWidget);
      expect(find.text('© OpenStreetMap'), findsOneWidget);

      await app.pumpWithin(
        tester,
        const PhotoMap(place: GrPhotoLocation(38.75, -9.25), zoom: 12),
      );
      await pumpUntil(tester, () => view() == (38.75, -9.25, 12.0));

      await app.dispose();
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.macOS,
    }),
  );
}
