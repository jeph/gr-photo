import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:gr_fake_camera/gr_fake_camera.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/looks/data/json_look_repository.dart';
import 'package:grphoto/src/looks/domain/looks_store.dart';
import 'package:grphoto/src/looks/presentation/look_spec.dart';

/// GR WORLD's name field: up to 32 of these
/// (research/protocol/image-control.md §2).
final _documentedName = RegExp(
  r'''^[a-zA-Z0-9@#%:.,/+\\"'`~^*=()<>\[\]!?&_ -]{1,32}$''',
);

void main() {
  late FakeGrCamera camera;
  late CameraSession session;

  /// Links a paired camera of [model].
  Future<void> connect({String model = 'RICOH GR IV'}) async {
    final config = FakeCameraConfig(
      bonded: true,
      model: model,
      bleLatency: Duration.zero,
    );
    camera = FakeGrCamera(config: config, media: syntheticMedia());
    session = CameraSession(
      GrCameraEnvironment(
        ble: camera.transport,
        wifi: camera.wifi,
        trace: (_) {},
        httpFactory: camera.httpClient,
      ),
      consent: WifiConsent(
        ask: (_) async => false,
        askAgain: (_) async => false,
        cameraApproved: () => false,
        joined: () async {},
      ),
    );
    await session.connectBluetooth(
      deviceId: config.deviceId,
      serial: config.serial,
    );
    addTearDown(() async {
      await session.close();
      await camera.close();
    });
  }

  for (final model in ['RICOH GR IV', 'RICOH GR IV Monochrome']) {
    test('a $model takes a look on each of its base images under the name '
        'GR Photo proposes for it in every language', () async {
      await connect(model: model);
      for (final locale in AppLocalizations.supportedLocales) {
        final l10n = lookupAppLocalizations(locale);
        for (final base in lookBases(session.body)) {
          final name = baseLabel(l10n, base);
          expect(name.runes.length, lessThanOrEqualTo(lookNameMaxLength));
          final slot = await session.looks.load(
            1,
            name: name,
            look: Look.onBase(base),
          );
          expect(slot.name, matches(_documentedName), reason: '$locale $name');
          expect(camera.lookSlot(1).name, slot.name);
        }
      }
    });
  }

  for (final (language, base, name, onCamera) in [
    ('cs', LookBase.softMonotone, 'Měkký monotón', 'Mekky monoton'),
    ('fr', LookBase.crossProcess, 'Traitement croisé', 'Traitement croise'),
    ('pl', LookBase.softMonotone, 'Łagodne jednostajne', 'Lagodne jednostajne'),
    ('tr', LookBase.crossProcess, 'Ters İşlem', 'Ters Islem'),
    ('da', LookBase.cineGreen, 'Biograf (grøn)', 'Biograf (gron)'),
    ('el', LookBase.bleachBypass, 'Παράλειψη Λεύκανσης', 'Bleach Bypass'),
    ('ru', LookBase.positiveFilm, 'Позитивная пленка', 'Positive Film'),
    ('th', LookBase.cineGreen, 'โรงภาพยนตร์ (สีเขียว)', 'Cinema (Green)'),
    ('ja', LookBase.hdrTone, 'HDR調', 'HDR Tone'),
  ]) {
    test('$name, as GR Photo names a look in $language, is $onCamera on the '
        'camera', () {
      expect(baseLabel(lookupAppLocalizations(Locale(language)), base), name);
      expect(cameraLookName(name, base), onCamera);
    });
  }

  test('a look the released version saved under a name the camera refuses '
      'loads into a slot, and the library stays as it was', () async {
    // On Positive Film, as a camera's slot holds it, in Base64.
    const data =
        'AQAGDAABAQAC/wMABAAFAAYAEwAUABUBFgEXAgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=';
    final dataDir = await Directory.systemTemp.createTemp('grphoto_looks_');
    addTearDown(() => dataDir.delete(recursive: true));
    final file = File('${dataDir.path}/looks.json');
    const saved =
        '{"looks": [{"id": "gsv1x7k2p0", "name": "Позитивная пленка", '
        '"data": "$data", "created": "2026-11-10T21:15:30.123456", '
        '"source": "R0000001.JPG", "photoData": "$data", '
        '"photoOrientation": 6}]}';
    await file.writeAsString(saved);
    await connect();

    final store = await LooksStore.load(JsonLookRepository(dataDir));
    final look = store.looks.single;
    expect(look.name, 'Позитивная пленка');
    await session.looks.load(3, name: look.name, look: look.look!);

    expect(camera.lookSlot(3).name, 'Positive Film');
    expect(camera.lookSlot(3).data, base64Decode(data));
    await store.flush();
    expect(await file.readAsString(), saved);
    expect(store.looks.single.name, 'Позитивная пленка');
  });
}
