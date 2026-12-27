import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:grphoto/main.dart' as app;
import 'package:grphoto/src/library/presentation/shot_cell.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/virtual_camera.dart';

/// The phone app on an emulator or simulator against the virtual camera
/// program, whose control API plays the user at the camera: pairing, the
/// Library and downloads, then the camera's Wi-Fi dropping, a new shot, the
/// camera turned off and on, and the camera out of range and back.
///
/// Run with `tool/virtual_camera_test.sh <device>`, which starts the
/// program. Skipped without it, when all integration tests run. The Mac has
/// its own, desktop_virtual_camera_test.dart.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'pair, download, and come back after each loss',
    (tester) async {
      final camera = VirtualCameraControl();
      addTearDown(camera.close);

      await deleteVirtualCameraData();
      await app.main();

      // Pairing, with the camera's own steps done at the camera.
      await tapWhenShown(tester, const Key('cameras-add'));
      await camera.act('pairing', {'do': 'open'});
      await tapWhenShown(tester, const Key('pair-add-1234567'));
      await tapWhenShown(tester, const Key('pair-start'));
      await waitForCamera(tester, camera, 'pairing', 'pending');
      await camera.act('pairing', {'do': 'confirm'});
      await tapWhenShown(tester, const Key('pairing-done-button'));

      // The Library joins the camera's Wi-Fi; Android asks the first time.
      await tapWhenShown(tester, const Key('camera-card-library'));
      if (Platform.isAndroid) {
        await tapWhenShown(tester, const Key('wifi-consent-join'));
      }
      await _waitForPill(tester, 'Wi-Fi');
      final cells = find.byType(ShotCell);
      await pumpUntil(
        tester,
        () => cells.evaluate().isNotEmpty,
        reason: 'the shots in the Library',
      );

      // The newest shots are a JPEG and a DNG: each kind has its own action.
      for (final (index, kind) in [(0, 'jpeg'), (1, 'raw')]) {
        await tester.longPress(cells.at(index));
        await tapWhenShown(tester, ValueKey('selection-download:$kind'));
        await pumpUntil(
          tester,
          () =>
              tester.widget<ShotCell>(cells.at(index)).mark ==
              CellMark.downloaded,
          timeout: const Duration(seconds: 90),
          reason: 'the $kind shot saved to the photo library',
        );
      }

      // The camera's Wi-Fi drops, and the app gets it back by itself.
      await camera.act('wifi', {'on': false});
      await _waitForPill(tester, 'Reconnecting…');
      await _waitForPill(tester, 'Wi-Fi');

      // A shot taken at the camera shows up without a refresh.
      String newest() => tester.widget<ShotCell>(cells.first).shot.key;
      final before = newest();
      await camera.act('add-picture');
      await pumpUntil(
        tester,
        () => newest() != before,
        reason: 'the new shot in the Library',
      );

      // Turned off, the camera is left off; turned on, its Wi-Fi is joined.
      await camera.act('power-off');
      await _waitForPill(tester, 'Camera off');
      await camera.act('power-on');
      await _waitForPill(tester, 'Wi-Fi');

      // Out of range the pages close; back in range the Library opens again.
      await camera.act('range', {'on': false});
      final library = find
          .byKey(const Key('camera-card-library'))
          .hitTestable();
      await pumpUntil(
        tester,
        () => library.evaluate().isNotEmpty,
        timeout: const Duration(minutes: 3),
        reason: 'the Library to close with the camera out of range',
      );
      await camera.act('range', {'on': true});
      await tester.tap(library);
      await _waitForPill(tester, 'Wi-Fi');
      expect(cells, findsWidgets);
    },
    skip: !hasVirtualCamera,
    timeout: const Timeout(Duration(minutes: 10)),
  );
}

/// Waits until the camera pill words the link as [words].
Future<void> _waitForPill(WidgetTester tester, String words) => waitForText(
  tester,
  const Key('camera-pill-state'),
  RegExp('${RegExp.escape(words)}\$'),
);
