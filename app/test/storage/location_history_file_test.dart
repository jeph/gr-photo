import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gr_camera/gr_camera.dart';

import 'saved_files.dart';

void main() {
  late SavedFiles files;

  setUp(() async {
    files = await SavedFiles.create();
    await files.writeJson('data/cameras.json', {
      'cameras': [
        {
          'paired': {
            'deviceId': '00:00:5E:00:53:01',
            'serialNumber': '1234567',
            'modelName': 'RICOH GR IV',
          },
          'name': 'Street',
          'pairedAt': '2026-11-07T09:41:00.000Z',
          'backgroundGeotagging': true,
        },
      ],
    });
  });

  test('location-history/<day>.txt gives photos their place, and the '
      "phone's next positions go after what is there", () {
    final now = DateTime.utc(2026, 11, 12, 13);
    return withClock(Clock.fixed(now), () async {
      const evening = '1794441000000,12.25,-34.5,8.5,40.0\n';
      // 11:30 and 11:58 of the next day, with lines between them that hold
      // no position; the later one has neither accuracy nor altitude.
      const morning =
          '1794483000000,1.5,2.5,10.0,\n'
          'garbage\n'
          '1794484680000,3.5,4.5,10.0\n'
          '1794484680000,95.0,4.5,10.0,\n'
          '1794484680000,-3.5,4.5,,\n';
      await files.writeText('data/location-history/2026-11-11.txt', evening);
      await files.writeText('data/location-history/2026-11-12.txt', morning);

      final app = await files.start();
      final geotag = app.models.geotag;
      Future<LocationFix?> place(DateTime taken) =>
          geotag.backgroundPlace('1234567', taken);

      final first = (await place(DateTime.utc(2026, 11, 11, 23, 55)))!;
      expect(first.time, DateTime.utc(2026, 11, 11, 23, 50));
      expect(first.latitude, 12.25);
      expect(first.longitude, -34.5);
      expect(first.accuracy, 8.5);
      expect(first.altitude, 40);

      final second = (await place(DateTime.utc(2026, 11, 12, 11, 31)))!;
      expect(second.time, DateTime.utc(2026, 11, 12, 11, 30));
      expect(second.latitude, 1.5);
      expect(second.altitude, isNull);

      final third = (await place(DateTime.utc(2026, 11, 12, 12)))!;
      expect(third.time, DateTime.utc(2026, 11, 12, 11, 58));
      expect(third.latitude, -3.5);
      expect(third.accuracy, double.infinity);

      // Positions the phone recorded by itself: 12:20 with everything it
      // can say, and one from the next UTC day.
      app.location
        ..recordHistory(
          LocationFix(
            latitude: 5,
            longitude: -6.125,
            accuracy: 12,
            altitude: 30.5,
            time: DateTime.utc(2026, 11, 12, 12, 20),
          ),
        )
        ..recordHistory(
          LocationFix(
            latitude: 7.5,
            longitude: 8.5,
            accuracy: 20,
            time: DateTime.utc(2026, 11, 13, 8).toLocal(),
          ),
        );
      await geotag.drainHistory();
      expect(
        {
          for (final MapEntry(:key, :value) in files.contents().entries)
            if (key.startsWith('data/location-history'))
              key: String.fromCharCodes(value),
        },
        {
          'data/location-history/2026-11-11.txt': evening,
          'data/location-history/2026-11-12.txt':
              '${morning}1794486000000,5.0,-6.125,12.0,30.5\n',
          'data/location-history/2026-11-13.txt':
              '1794556800000,7.5,8.5,20.0,\n',
        },
      );
    });
  });
}
