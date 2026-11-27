import 'dart:convert';
import 'dart:io';

import 'package:gr2_emulator/gr2_emulator.dart';
import 'package:gr2_emulator/src/control/configuration.dart';
import 'package:test/test.dart';

import '../e2e/e2e_support.dart';

const _maxRemaining = 0x7FFFFFFF;

void main() {
  for (final (format, cost) in [
    (PictSize.large, 1),
    (PictSize.raw, 15),
    (PictSize.rawJpeg, 16),
  ]) {
    test('derived remaining frames saturate for format $format', () {
      final properties = PropertyStore()..set(Gr2Property.pictSize, format);
      final storages = Storages(
        properties,
        const CameraOptions(jpegFrameBytes: 1, dngFrameBytes: 15),
        internalCapacityBytes: (1 << 32) * cost,
      );
      addTearDown(properties.dispose);
      addTearDown(storages.dispose);
      expect(storages.frameBytes, cost);
      for (final (frames, expected) in [
        (1 << 32, _maxRemaining),
        (_maxRemaining + 1, _maxRemaining),
        (_maxRemaining, _maxRemaining),
        (_maxRemaining - 1, _maxRemaining - 1),
        (1, 1),
        (0, 0),
      ]) {
        storages.internal.usedBytes =
            storages.internal.capacityBytes - frames * cost;
        storages.refreshRemaining();
        expect(storages.remainingFrames, expected, reason: '$frames frames');
        expect(properties.get(Gr2Property.remainingFrame), expected);
      }

      // Saturation belongs to the fake estimate, not the property word store.
      properties.set(Gr2Property.remainingFrame, 0x80000000);
      expect(properties.get(Gr2Property.remainingFrame), -0x80000000);
      properties.set(Gr2Property.remainingFrame, 0x100000000);
      expect(properties.get(Gr2Property.remainingFrame), 0);
    });
  }

  test('accepted low cost stays nonnegative through real /v1/props', () async {
    final directory = Directory.systemTemp.createTempSync('gr2-remain-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final config = File('${directory.path}/config.json')
      ..writeAsStringSync(
        jsonEncode({
          'camera': {
            'jpegFrameBytes': 15,
            'mountDurationMs': 0,
            'accessPointStartDurationMs': 0,
          },
          'media': {
            'movieViewLongEdge': 48,
            'thumbnailWidth': 32,
            'thumbnailHeight': 24,
          },
        }),
      );
    final parsed = Gr2CommandConfiguration.fromArguments(
      gr2ArgumentParser().parse([
        '--config',
        config.path,
        '--pictures',
        '0',
        '--port',
        '0',
      ]),
    );
    expect(parsed.emulator.camera.jpegFrameBytes, 15);
    final emulator = Gr2Emulator(options: parsed.emulator);
    addTearDown(emulator.close);
    await emulator.start();
    final storages = emulator.camera.storages;
    expect(storages.active.freeBytes ~/ 15, greaterThan(_maxRemaining));
    await _expectRemaining(emulator, _maxRemaining);

    for (final (frames, expected) in [
      (_maxRemaining + 1, _maxRemaining),
      (_maxRemaining, _maxRemaining),
      (_maxRemaining - 1, _maxRemaining - 1),
      (1, 1),
      (0, 0),
    ]) {
      storages.active.usedBytes = storages.active.capacityBytes - frames * 15;
      storages.refreshRemaining();
      await _expectRemaining(emulator, expected);
    }
  });

  test('huge admitted capacity cannot wrap /v1/props remain to zero', () async {
    // Model the import's maximum admitted byte count, without creating files.
    const used = 1 << 61;
    final capacity = cardCapacity(used);
    expect(capacity, 1 << 62);
    final emulator = Gr2Emulator(
      options: const Gr2EmulatorOptions(
        generatedPictures: 0,
        camera: CameraOptions(
          mountDuration: Duration.zero,
          accessPointStartDuration: Duration.zero,
        ),
      ),
    );
    addTearDown(emulator.close);
    await emulator.start();
    final storages = emulator.camera.storages
      ..insertCard(StorageMedium(capacityBytes: capacity, usedBytes: used));
    await until(() => storages.databaseReady);
    final quotient = storages.active.freeBytes ~/ storages.frameBytes;
    expect(quotient, 1 << 38);
    expect(quotient.toSigned(32), 0, reason: 'old property store wrap');
    await _expectRemaining(emulator, _maxRemaining);
  });
}

Future<void> _expectRemaining(Gr2Emulator emulator, int expected) async {
  final props = await cameraJson(emulator.port, '/v1/props');
  final storages = props['storages'] as List<dynamic>;
  final card = storages.first as Map<String, dynamic>;
  expect(card['name'], 'sd1');
  expect(card['equipped'], isTrue);
  expect(card['writable'], isTrue);
  expect(card['available'], isTrue);
  expect(card['remain'], expected);
  expect(emulator.camera.properties.get(Gr2Property.remainingFrame), expected);
}
