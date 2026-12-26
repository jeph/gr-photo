import 'package:flutter_test/flutter_test.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/src/cameras/domain/saved_camera.dart';

import 'saved_files.dart';

/// A camera paired over Bluetooth, with every field an entry can have.
const Map<String, Object?> _bluetooth = {
  'paired': {
    'deviceId': '00:00:5E:00:53:01',
    'serialNumber': '1234567',
    'modelName': 'RICOH GR IV HDF',
    'firmwareRevision': '1.20',
    'bluetoothDeviceName': 'GR_H005301',
    'bluetoothMacAddress': '00:00:5E:00:53:01',
  },
  'name': 'Street',
  'pairedAt': '2026-11-07T09:41:00.000Z',
  'wifiApproved': true,
  'liveGeotagging': true,
  'backgroundGeotagging': true,
  'syncClock': false,
  'storeLocationInfoPending': true,
};

/// A GR II, which has no Bluetooth (0.0.21 and later).
const Map<String, Object?> _wifiOnly = {
  'paired': {
    'deviceId': '',
    'serialNumber': '1234568',
    'modelName': 'GR II',
    'firmwareRevision': '03.00',
    'bluetoothDeviceName': null,
    'bluetoothMacAddress': null,
    'wifiSsid': 'GR_005302',
    'wifiPassphrase': 'made-up-1',
  },
  'name': 'Pocket',
  'pairedAt': '2026-12-02T18:30:15.250Z',
  'wifiApproved': true,
};

/// A camera as 0.0.1 saved one whose details it could not read.
const Map<String, Object?> _oldest = {
  'paired': {
    'deviceId': '00:00:5E:00:53:03',
    'serialNumber': '1234569',
    'modelName': null,
    'firmwareRevision': null,
    'bluetoothDeviceName': null,
    'bluetoothMacAddress': null,
  },
  'name': 'GR camera',
  'pairedAt': '2026-11-08T07:00:00.000Z',
};

void main() {
  late SavedFiles files;

  setUp(() async => files = await SavedFiles.create());

  test('cameras.json loads every kind of camera in its order, skips the '
      'entries it cannot read, and is written back as it was', () async {
    await files.writeJson('data/cameras.json', {
      'cameras': [
        _bluetooth,
        // No serial number, no date, not an entry.
        {
          'paired': {'deviceId': '00:00:5E:00:53:04'},
          'name': 'Broken',
          'pairedAt': '2026-11-07T09:41:00.000Z',
        },
        {..._oldest, 'pairedAt': 'yesterday'},
        'GR',
        _wifiOnly,
        _oldest,
      ],
    });
    final app = await files.start();
    final [bluetooth, wifiOnly, oldest] = app.models.cameras.cameras;

    expect(app.models.cameras.current, same(bluetooth));
    expect(bluetooth.serial, '1234567');
    expect(bluetooth.paired.deviceId, '00:00:5E:00:53:01');
    expect(bluetooth.paired.modelName, 'RICOH GR IV HDF');
    expect(bluetooth.firmware, '1.20');
    expect(bluetooth.paired.bluetoothDeviceName, 'GR_H005301');
    expect(bluetooth.paired.bluetoothMacAddress, '00:00:5E:00:53:01');
    expect(bluetooth.isWifiOnly, isFalse);
    expect(bluetooth.name, 'Street');
    expect(bluetooth.pairedAt, DateTime.utc(2026, 11, 7, 9, 41));
    expect(bluetooth.wifiApproved, isTrue);
    expect(bluetooth.liveGeotagging, isTrue);
    expect(bluetooth.backgroundGeotagging, isTrue);
    expect(bluetooth.syncClock, isFalse);
    expect(bluetooth.storeLocationInfoPending, isTrue);

    expect(wifiOnly.serial, '1234568');
    expect(wifiOnly.paired.deviceId, isEmpty);
    expect(wifiOnly.isWifiOnly, isTrue);
    expect(wifiOnly.modelName, 'GR II');
    expect(wifiOnly.firmware, '03.00');
    expect(wifiOnly.wifiSsid, 'GR_005302');
    expect(wifiOnly.wifiPassphrase, 'made-up-1');
    expect(wifiOnly.name, 'Pocket');
    expect(wifiOnly.wifiApproved, isTrue);

    expect(oldest.serial, '1234569');
    expect(oldest.modelName, isNull);
    expect(oldest.firmware, isNull);
    expect(oldest.wifiSsid, isNull);
    expect(oldest.name, 'GR camera');
    expect(oldest.wifiApproved, isFalse);
    expect(oldest.liveGeotagging, isFalse);
    expect(oldest.backgroundGeotagging, isFalse);
    expect(oldest.syncClock, isTrue);
    expect(oldest.storeLocationInfoPending, isNull);

    await app.models.cameras.rename('1234569', 'Spare');
    expect(await files.readJson('data/cameras.json'), {
      'cameras': [
        _bluetooth,
        _wifiOnly,
        {..._oldest, 'name': 'Spare'},
      ],
    });
  });

  test('an entry with nothing but what a camera needs loads, and is written '
      'back with the fields it lacked empty', () async {
    await files.writeJson('data/cameras.json', {
      'cameras': [
        {
          'paired': {'serialNumber': '1234567'},
          'name': 'Street',
          'pairedAt': '2026-11-07T09:41:00.000Z',
        },
      ],
    });
    final app = await files.start();
    final camera = app.models.cameras.cameras.single;
    expect(camera.serial, '1234567');
    expect(camera.paired.deviceId, isEmpty);
    expect(camera.isWifiOnly, isFalse);

    await app.models.cameras.rename('1234567', 'Night');
    expect(await files.readJson('data/cameras.json'), {
      'cameras': [
        {
          'paired': {
            'deviceId': '',
            'serialNumber': '1234567',
            'modelName': null,
            'firmwareRevision': null,
            'bluetoothDeviceName': null,
            'bluetoothMacAddress': null,
          },
          'name': 'Night',
          'pairedAt': '2026-11-07T09:41:00.000Z',
        },
      ],
    });
  });

  test('a camera is written with the fields that are not as they start, the '
      'one used last first', () async {
    final app = await files.start();
    final cameras = app.models.cameras;
    Future<Object?> saved() => files.readJson('data/cameras.json');

    await cameras.add(
      SavedCamera(
        paired: const GrPairedCamera(
          deviceId: '00:00:5E:00:53:01',
          serialNumber: '1234567',
          modelName: 'RICOH GR IV',
          firmwareRevision: '1.10',
          bluetoothDeviceName: 'GR_H005301',
          bluetoothMacAddress: '00:00:5E:00:53:01',
        ),
        name: 'GR IV',
        // Written in UTC, whatever the phone's zone.
        pairedAt: DateTime.utc(2026, 11, 7, 9, 41).toLocal(),
      ),
    );
    const paired = {
      'deviceId': '00:00:5E:00:53:01',
      'serialNumber': '1234567',
      'modelName': 'RICOH GR IV',
      'firmwareRevision': '1.10',
      'bluetoothDeviceName': 'GR_H005301',
      'bluetoothMacAddress': '00:00:5E:00:53:01',
    };
    const added = {
      'paired': paired,
      'name': 'GR IV',
      'pairedAt': '2026-11-07T09:41:00.000Z',
    };
    expect(await saved(), {
      'cameras': [added],
    });

    await cameras.recordFirmware('1234567', '1.20');
    await cameras.markWifiApproved('1234567');
    await cameras.setLiveGeotagging('1234567', on: true);
    await cameras.setBackgroundGeotagging('1234567', on: true);
    await cameras.setSyncClock('1234567', on: false);
    final changed = {
      ...added,
      'paired': {...paired, 'firmwareRevision': '1.20'},
      'wifiApproved': true,
      'liveGeotagging': true,
      'backgroundGeotagging': true,
      'syncClock': false,
      'storeLocationInfoPending': true,
    };
    expect(await saved(), {
      'cameras': [changed],
    });

    await cameras.add(
      SavedCamera(
        paired: const GrPairedCamera(
          deviceId: '',
          serialNumber: '1234568',
          modelName: 'GR II',
          firmwareRevision: '03.00',
          wifiSsid: 'GR_005302',
          wifiPassphrase: 'made-up-1',
        ),
        name: 'Pocket',
        pairedAt: DateTime.utc(2026, 12, 2, 18, 30, 15, 250),
        wifiApproved: true,
      ),
    );
    expect(await saved(), {
      'cameras': [_wifiOnly, changed],
    });

    await cameras.updateWifi(
      '1234568',
      ssid: ' GR_005303 ',
      passphrase: 'made-up-2',
    );
    await cameras.select('1234567');
    // Off is waiting to be written to the camera: false, not left out.
    await cameras.setLiveGeotagging('1234567', on: false);
    await cameras.setBackgroundGeotagging('1234567', on: false);
    await cameras.setSyncClock('1234567', on: true);
    expect(await saved(), {
      'cameras': [
        {
          ...added,
          'paired': {...paired, 'firmwareRevision': '1.20'},
          'wifiApproved': true,
          'storeLocationInfoPending': false,
        },
        {
          ..._wifiOnly,
          'paired': {
            ..._wifiOnly['paired']! as Map<String, Object?>,
            'wifiSsid': 'GR_005303',
            'wifiPassphrase': 'made-up-2',
          },
        },
      ],
    });

    await cameras.remove('1234567');
    await cameras.remove('1234568');
    expect(await saved(), {'cameras': <Object?>[]});
  });
}
