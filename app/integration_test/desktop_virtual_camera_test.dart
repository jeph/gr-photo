import 'package:flutter_test/flutter_test.dart';
import 'package:grphoto/main.dart' as app;
import 'package:grphoto/src/library/presentation/desktop_library_page.dart';
import 'package:grphoto/src/library/presentation/shot_cell.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/virtual_camera.dart';

/// The Mac app in a VM against the virtual camera program, whose control API
/// plays the user at the camera. Each step below starts where the one before
/// it left the app.
///
/// Run with `tool/virtual_camera_test.sh macos`, which starts both. Skipped
/// otherwise, when all integration tests run.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'pair, download, and come back after each loss',
    (tester) async {
      final camera = VirtualCameraControl();
      addTearDown(camera.close);
      await deleteVirtualCameraData();
      await app.main();

      await _pair(tester, camera);
      await _libraryOpensByItself(tester);
      await _download(tester);
      await _wifiDrops(tester, camera);
      await _newShot(tester, camera);
      await _cameraOffAndOn(tester, camera);
      await _outOfRangeAndBack(tester, camera);
    },
    skip: !hasVirtualCamera,
    timeout: const Timeout(Duration(minutes: 10)),
  );
}

final Finder _cells = find.byType(ShotCell);

/// What the sidebar says of the camera; on its Wi-Fi with the battery after
/// it.
Future<void> _waitForState(
  WidgetTester tester,
  Pattern words, {
  Duration timeout = const Duration(seconds: 90),
}) => waitForText(
  tester,
  const Key('sidebar-camera-state-1234567'),
  words,
  timeout: timeout,
);

final _onWifi = RegExp(r'Wi-Fi, \d+%$');

/// Pairing, with the camera's own steps done at the camera.
Future<void> _pair(WidgetTester tester, VirtualCameraControl camera) async {
  await tapWhenShown(tester, const Key('cameras-add'));
  await camera.act('pairing', {'do': 'open'});
  await tapWhenShown(tester, const Key('pair-add-1234567'));
  await tapWhenShown(tester, const Key('pair-start'));
  await waitForCamera(tester, camera, 'pairing', 'pending');
  await camera.act('pairing', {'do': 'confirm'});
  await tapWhenShown(tester, const Key('pairing-done-button'));
}

/// The window opens on the Library, which joins the camera's Wi-Fi.
Future<void> _libraryOpensByItself(WidgetTester tester) async {
  await _waitForState(tester, _onWifi);
  await pumpUntil(
    tester,
    () => _cells.evaluate().isNotEmpty,
    reason: 'the shots in the Library',
  );
}

/// The newest shots are a JPEG and a DNG: each kind has its own action.
Future<void> _download(WidgetTester tester) async {
  for (final (index, kind) in [(0, 'jpeg'), (1, 'raw')]) {
    await tester.longPress(_cells.at(index));
    await tapWhenShown(tester, ValueKey('selection-download:$kind'));
    await pumpUntil(
      tester,
      () =>
          tester.widget<ShotCell>(_cells.at(index)).mark == CellMark.downloaded,
      timeout: const Duration(seconds: 90),
      reason: 'the $kind shot saved to Pictures',
    );
  }
}

/// The camera's Wi-Fi drops, and the app gets it back by itself.
Future<void> _wifiDrops(
  WidgetTester tester,
  VirtualCameraControl camera,
) async {
  await camera.act('wifi', {'on': false});
  await _waitForState(tester, 'Reconnecting…');
  await _waitForState(tester, _onWifi);
}

/// A shot taken at the camera shows up without a refresh.
Future<void> _newShot(WidgetTester tester, VirtualCameraControl camera) async {
  String newest() => tester.widget<ShotCell>(_cells.first).shot.key;
  final before = newest();
  await camera.act('add-picture');
  await pumpUntil(
    tester,
    () => newest() != before,
    reason: 'the new shot in the Library',
  );
}

/// Turned off, the camera is left off; turned on, its Wi-Fi is joined.
Future<void> _cameraOffAndOn(
  WidgetTester tester,
  VirtualCameraControl camera,
) async {
  await camera.act('power-off');
  await _waitForState(tester, 'Camera off');
  await camera.act('power-on');
  await _waitForState(tester, _onWifi);
}

/// Out of range the Library stays open; back in range, choosing it again
/// connects.
Future<void> _outOfRangeAndBack(
  WidgetTester tester,
  VirtualCameraControl camera,
) async {
  final library = find.byType(DesktopLibraryPage).hitTestable();
  await camera.act('range', {'on': false});
  await _waitForState(
    tester,
    RegExp('Not (nearby|connected)'),
    timeout: const Duration(minutes: 3),
  );
  expect(library, findsOneWidget);
  await camera.act('range', {'on': true});
  await tapWhenShown(tester, const Key('sidebar-library'));
  await _waitForState(tester, _onWifi);
  expect(library, findsOneWidget);
  expect(_cells, findsWidgets);
}
