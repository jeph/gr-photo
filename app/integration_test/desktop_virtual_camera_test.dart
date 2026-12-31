import 'dart:async';
import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grphoto/main.dart' as app;
import 'package:grphoto/src/app/desktop_shell.dart';
import 'package:grphoto/src/downloads/domain/media_saver.dart';
import 'package:grphoto/src/downloads/domain/save_destination.dart';
import 'package:grphoto/src/library/presentation/desktop_library_page.dart';
import 'package:grphoto/src/library/presentation/desktop_shot_grid.dart';
import 'package:grphoto/src/library/presentation/desktop_whole_photo.dart';
import 'package:grphoto/src/library/presentation/shot_cell.dart';
import 'package:grphoto/src/settings/domain/download_album.dart';
import 'package:grphoto/src/settings/domain/settings.dart';
import 'package:grphoto/src/shared/scope.dart';
import 'package:grphoto/src/shared/widgets/desktop_pressable.dart';
import 'package:grphoto/src/shared/window/desktop_window.dart';
import 'package:grphoto/src/shoot/presentation/desktop_shoot_page.dart';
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
    'pair, download, shoot, and come back after each loss',
    (tester) async {
      final camera = VirtualCameraControl();
      addTearDown(camera.close);
      await deleteVirtualCameraData();
      await app.main();

      await _settingLeftOn(tester, camera);
      await _cancelPairing(tester, camera);
      await _pair(tester, camera);
      await _joinForLibrary(tester);
      await _download(tester);
      await _viewer(tester);
      await _shootWithRemote(tester, camera);
      await _shootInLiveView(tester, camera);
      await _looks(tester);
      await _wifiDrops(tester, camera);
      await _newShot(tester, camera);
      await _cameraOffAndOn(tester, camera);
      await _staysOnline(tester, camera);
      await _outOfRangeAndBack(tester, camera);
      await _closeAndOpenAgain(tester, camera);
      await _cameraPage(tester, camera);
      await _folderInFinder(tester);
    },
    skip: !hasVirtualCamera,
    timeout: const Timeout(Duration(minutes: 10)),
  );
}

final Finder _cells = find.byType(DesktopShotCell);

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

final _onBluetooth = RegExp(r'Bluetooth, \d+%$');
final _onWifi = RegExp(r'Wi-Fi, \d+%$');

/// From the welcome screen until the Bluetooth setting is on; macOS's prompt
/// answers itself.
Future<void> _prepare(WidgetTester tester) async {
  await tapWhenShown(tester, const Key('pair-add-1234567'));
  await tapWhenShown(tester, const Key('pairing-continue'));
}

/// The setting outlives what should have turned it off: it is offered at once
/// and again before another pairing.
Future<void> _settingLeftOn(
  WidgetTester tester,
  VirtualCameraControl camera,
) async {
  await tapWhenShown(tester, const Key('cameras-add'));
  await camera.act('pairing', {'do': 'open'});
  await _prepare(tester);
  await _waitForButton(tester, const Key('pair-start'));
  await camera.act('pairing-setting', {'do': 'kill'});
  await _waitForButton(tester, const Key('leftover-turn-off'));
  await tapWhenShown(tester, const Key('pairing-close'));

  await tapWhenShown(tester, const Key('cameras-add'));
  await tapWhenShown(tester, const Key('leftover-turn-off'));
  await _waitForButton(tester, const Key('pairing-cancel'));
  expect((await camera.state())['pairingSetting'], isNot('left-on'));
}

/// Cancelling with the setting on says when it is off again.
Future<void> _cancelPairing(
  WidgetTester tester,
  VirtualCameraControl camera,
) async {
  await _prepare(tester);
  await _waitForButton(tester, const Key('pair-start'));
  expect((await camera.state())['pairingSetting'], 'held');
  await tapWhenShown(tester, const Key('pairing-cancel'));
  await _waitForButton(tester, const Key('pairing-try-again'));
  expect((await camera.state())['pairingSetting'], isNot('held'));
  await tapWhenShown(tester, const Key('pairing-try-again'));
}

Future<void> _waitForButton(WidgetTester tester, Key key) => pumpUntil(
  tester,
  () => find.byKey(key).hitTestable().evaluate().isNotEmpty,
  reason: '$key',
);

/// Pairing, with the camera's own steps done at the camera.
Future<void> _pair(WidgetTester tester, VirtualCameraControl camera) async {
  await tapWhenShown(tester, const Key('pairing-continue'));
  await tapWhenShown(tester, const Key('pair-start'));
  await waitForCamera(tester, camera, 'pairing', 'pending');
  await camera.act('pairing', {'do': 'confirm'});
  await tapWhenShown(tester, const Key('pairing-done-button'));
}

/// The window opens on the Library, which joins the camera's Wi-Fi only once
/// Connect is pressed.
Future<void> _joinForLibrary(WidgetTester tester) async {
  await _waitForState(tester, _onBluetooth);
  await tapWhenShown(tester, const Key('page-connect'));
  await _waitForState(tester, _onWifi);
  await pumpUntil(
    tester,
    () => _cells.evaluate().isNotEmpty,
    reason: 'the shots in the Library',
  );
}

/// The newest shots are a JPEG and a DNG, downloaded one by one; the two after
/// them, one of which has both, together.
Future<void> _download(WidgetTester tester) async {
  Future<void> marked(int index) => pumpUntil(
    tester,
    () =>
        tester.widget<DesktopShotCell>(_cells.at(index)).mark ==
        CellMark.downloaded,
    timeout: const Duration(seconds: 90),
    reason: 'shot $index saved to Pictures',
  );
  for (final index in [0, 1]) {
    await _click(tester, index);
    await tapWhenShown(tester, const Key('library-download'));
    await marked(index);
  }
  await _click(tester, 2);
  await tester.sendKeyDownEvent(
    LogicalKeyboardKey.shiftLeft,
    physicalKey: PhysicalKeyboardKey.shiftLeft,
  );
  await _click(tester, 3);
  await tester.sendKeyUpEvent(
    LogicalKeyboardKey.shiftLeft,
    physicalKey: PhysicalKeyboardKey.shiftLeft,
  );
  await tapWhenShown(tester, const Key('library-download'));
  await tapWhenShown(tester, const Key('download-all'));
  await marked(2);
  await marked(3);
}

/// A release build has no key names, by which the tester would find the
/// physical key.
Future<void> _press(
  WidgetTester tester,
  LogicalKeyboardKey key,
  PhysicalKeyboardKey physicalKey,
) => tester.sendKeyEvent(key, physicalKey: physicalKey);

/// A click on a shot of its own, not the second one of a double click.
Future<void> _click(WidgetTester tester, int index) async {
  await tester.pump(const Duration(milliseconds: 600));
  await tester.tap(_cells.at(index), kind: PointerDeviceKind.mouse);
  await tester.pump();
}

/// Return enlarges the shot chosen, the arrow moves on, and Esc comes back to
/// the one shown last.
Future<void> _viewer(WidgetTester tester) async {
  final viewer = find.byType(DesktopWholePhoto);
  await _click(tester, 0);
  await _press(tester, LogicalKeyboardKey.enter, PhysicalKeyboardKey.enter);
  await pumpUntil(
    tester,
    () => viewer.evaluate().isNotEmpty,
    reason: 'the viewer',
  );
  await _press(
    tester,
    LogicalKeyboardKey.arrowRight,
    PhysicalKeyboardKey.arrowRight,
  );
  await tester.pump();
  await _press(tester, LogicalKeyboardKey.escape, PhysicalKeyboardKey.escape);
  await pumpUntil(
    tester,
    () => viewer.evaluate().isEmpty,
    reason: 'the Library again',
  );
  expect(tester.widget<DesktopShotCell>(_cells.at(1)).active, isTrue);
}

final Finder _shutter = find.byKey(const Key('shoot-shutter'));

/// Waits until the shutter takes a press.
Future<void> _waitForShutter(WidgetTester tester) => pumpUntil(
  tester,
  () => tester
      .widgetList<DesktopPressable>(_shutter)
      .any((shutter) => shutter.onPressed != null),
  timeout: const Duration(seconds: 90),
  reason: 'the shutter to take a press',
);

/// Remote takes a picture with a click and with Space.
Future<void> _shootWithRemote(
  WidgetTester tester,
  VirtualCameraControl camera,
) async {
  final photos = (await camera.state())['pictures']! as int;
  await tapWhenShown(tester, const Key('sidebar-shoot'));
  await tapWhenShown(tester, const ValueKey(ShootMode.remote));
  await _waitForShutter(tester);
  await tester.tap(_shutter);
  await waitForCamera(tester, camera, 'pictures', photos + 1);
  await _waitForShutter(tester);
  await _press(tester, LogicalKeyboardKey.space, PhysicalKeyboardKey.space);
  await waitForCamera(tester, camera, 'pictures', photos + 2);
}

/// Live view comes up, takes a setting and a picture, and opens the picture
/// from the row under it. Ends in the Library.
Future<void> _shootInLiveView(
  WidgetTester tester,
  VirtualCameraControl camera,
) async {
  await tapWhenShown(tester, const ValueKey(ShootMode.liveView));
  final aperture = find.byKey(const Key('shoot-stepper-av'));
  await pumpUntil(
    tester,
    () =>
        find.byKey(const Key('live-picture')).evaluate().isNotEmpty &&
        find
            .descendant(of: aperture, matching: find.text('f/3.2'))
            .evaluate()
            .isNotEmpty,
    timeout: const Duration(seconds: 90),
    reason: 'the live picture and the settings',
  );
  await tester.tap(
    find.descendant(
      of: aperture,
      matching: find.byIcon(Icons.chevron_right_rounded),
    ),
  );
  // The value, and the same in the row under it.
  await pumpUntil(
    tester,
    () =>
        find
            .descendant(of: aperture, matching: find.text('f/3.2'))
            .evaluate()
            .length ==
        2,
    reason: 'the aperture stepped to f/3.2',
  );

  await _waitForShutter(tester);
  await _press(tester, LogicalKeyboardKey.space, PhysicalKeyboardKey.space);
  final taken = find.descendant(
    of: find.byType(DesktopShootPage),
    matching: find.byType(CameraImage),
  );
  await pumpUntil(
    tester,
    () => taken.evaluate().length == 1,
    reason: 'the picture under live view',
  );
  await tester.tap(taken);
  final viewer = find.byType(DesktopWholePhoto);
  await pumpUntil(
    tester,
    () => viewer.evaluate().isNotEmpty,
    reason: 'the picture in the viewer',
  );
  await tapWhenShown(tester, const Key('whole-photo-close'));
  await pumpUntil(
    tester,
    () => viewer.evaluate().isEmpty,
    reason: 'the viewer closed',
  );
  await tapWhenShown(tester, const Key('sidebar-library'));
  await _waitForState(tester, _onWifi);
}

/// The look in C1 is changed, saved and loaded into C2. Quitting with changes
/// that are not saved asks first, and Cancel keeps the app.
Future<void> _looks(WidgetTester tester) async {
  await tapWhenShown(tester, const Key('sidebar-looks'));
  // The slots of a camera that is linked and on are read without it.
  final connect = find.byKey(const Key('looks-connect'));
  await pumpUntil(
    tester,
    () =>
        connect.evaluate().isNotEmpty ||
        find.text('Tokyo Night').evaluate().isNotEmpty,
    reason: 'Looks',
  );
  if (connect.evaluate().isNotEmpty) await tester.tap(connect);
  await pumpUntil(
    tester,
    () => find.text('Tokyo Night').evaluate().isNotEmpty,
    reason: 'the look in C1',
  );
  await tapWhenShown(tester, const Key('looks-slot-1'));
  await tapWhenShown(tester, const Key('look-base-next'));

  final shell = tester.element(find.byType(DesktopShell));
  final window = Provided.of<DesktopWindow>(shell);
  // The second one must not quit past the question about the first.
  unawaited(window.perform(WindowAction.quit));
  unawaited(window.perform(WindowAction.quit));
  await tapWhenShown(tester, const Key('look-leave-cancel'));

  await tapWhenShown(tester, const Key('look-save'));
  await tapWhenShown(tester, const Key('looks-name-ok'));
  await tapWhenShown(tester, const Key('look-load'));
  await tapWhenShown(tester, const Key('look-load-2'));
  await tapWhenShown(tester, const Key('looks-load-confirm'));
  await tapWhenShown(tester, const Key('look-editor-back'));
  await pumpUntil(
    tester,
    () => find.text('In C2').evaluate().isNotEmpty,
    reason: 'the look in C2',
  );
  await tapWhenShown(tester, const Key('sidebar-library'));
  await _waitForState(tester, _onWifi);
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
  String newest() => tester.widget<DesktopShotCell>(_cells.first).shot.key;
  final before = newest();
  await camera.act('add-picture');
  await pumpUntil(
    tester,
    () => newest() != before,
    reason: 'the new shot in the Library',
  );
}

/// Turned off, the camera is left off; turned on, its Wi-Fi is joined only with
/// Connect.
Future<void> _cameraOffAndOn(
  WidgetTester tester,
  VirtualCameraControl camera,
) async {
  await camera.act('power-off');
  await _waitForState(tester, 'Camera off');
  await camera.act('power-on');
  await _waitForState(tester, _onBluetooth);
  await tapWhenShown(tester, const Key('banner-connect'));
  await _waitForState(tester, _onWifi);
}

/// Ethernet is plugged in.
Future<void> _staysOnline(
  WidgetTester tester,
  VirtualCameraControl camera,
) async {
  await camera.act('computer-network', {'staysOnline': true});
  await pumpUntil(
    tester,
    () =>
        find.text('Still online over another connection').evaluate().isNotEmpty,
    reason: 'the sidebar to say that the Mac is online',
  );
}

/// Out of range the Library stays open; back in range, choosing it again links
/// the camera, and Connect joins its Wi-Fi.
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
  await _waitForState(tester, _onBluetooth);
  await tapWhenShown(tester, const Key('banner-connect'));
  await _waitForState(tester, _onWifi);
  expect(library, findsOneWidget);
  expect(_cells, findsWidgets);
}

/// The window closes, also from full screen, and lets go of the camera, which
/// stays alone while the app runs on. The app opened once more, as a click in
/// the Dock does, has its window back and links it by itself, over Bluetooth.
Future<void> _closeAndOpenAgain(
  WidgetTester tester,
  VirtualCameraControl camera,
) async {
  final shell = tester.element(find.byType(DesktopShell));
  final window = Provided.of<DesktopWindow>(shell);
  // No frame is drawn while the window is closed, so nothing can be pumped.
  Future<void> closedUntil(
    Future<bool> Function() done, {
    required String reason,
  }) async {
    final end = DateTime.now().add(const Duration(seconds: 40));
    while (!await done()) {
      if (DateTime.now().isAfter(end)) fail('timed out waiting for $reason');
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
  }

  Future<bool> alone() async {
    final state = await camera.state();
    return state['bluetoothLinks'] == 0 && state['wifiOn'] == false;
  }

  for (final fullScreen in [false, true]) {
    if (fullScreen) {
      await window.perform(WindowAction.toggleFullScreen);
      await pumpUntil(
        tester,
        () => window.fullScreen.value,
        reason: 'the full screen',
      );
      // The system's animation, during which it refuses to close the window.
      await tester.pump(const Duration(seconds: 3));
    }
    unawaited(window.perform(WindowAction.requestClose));
    await closedUntil(
      () async => window.closed.value && await alone(),
      reason: 'the window closed and the camera let go',
    );
    await Future<void>.delayed(const Duration(seconds: 5));
    expect(window.closed.value, isTrue);
    expect(await alone(), isTrue);

    final bundle = File(Platform.resolvedExecutable).parent.parent.parent.path;
    final opened = await Process.run('/usr/bin/open', [bundle]);
    expect(opened.exitCode, 0, reason: '${opened.stderr}');
    await closedUntil(
      () async => !window.closed.value,
      reason: 'the window open again',
    );
    // Asks the camera: the page shows what it said before the window closed
    // until its first frame.
    await waitForCamera(tester, camera, 'bluetoothLinks', 1);
    await _waitForState(tester, _onBluetooth);
    await tester.pump(const Duration(seconds: 5));
    expect((await camera.state())['wifiOn'], isFalse);
    await tapWhenShown(tester, const Key('banner-connect'));
    await _waitForState(tester, _onWifi);
    expect(find.byType(DesktopLibraryPage).hitTestable(), findsOneWidget);
    expect(window.fullScreen.value, isFalse);
  }
}

/// The camera's page leaves its Wi-Fi and joins it again, turns the camera
/// off and on, and says why it cannot be reached.
Future<void> _cameraPage(
  WidgetTester tester,
  VirtualCameraControl camera,
) async {
  await tapWhenShown(tester, const Key('sidebar-camera-1234567'));
  await tapWhenShown(tester, const Key('camera-wifi-disconnect'));
  await _waitForState(tester, _onBluetooth);
  await tapWhenShown(tester, const Key('camera-wifi-connect'));
  await _waitForState(tester, _onWifi);
  await tapWhenShown(tester, const Key('camera-wifi-disconnect'));
  await _waitForState(tester, _onBluetooth);

  final power = find.byKey(const Key('camera-power'));
  // Off, the camera is linked again all the same: the button says which.
  for (final next in ['Turn GR IV on', 'Turn GR IV off']) {
    await tapWhenShown(tester, const Key('camera-power'));
    await pumpUntil(
      tester,
      () => tester.widget<DesktopPressable>(power).label == next,
      timeout: const Duration(seconds: 90),
      reason: 'the button to say $next',
    );
    await _waitForState(tester, _onBluetooth);
  }

  await tapWhenShown(tester, const Key('camera-bluetooth-disconnect'));
  await camera.act('range', {'on': false});
  await tapWhenShown(tester, const Key('camera-bluetooth-connect'));
  const retry = Key('connect-retry');
  await pumpUntil(
    tester,
    () => find.byKey(retry).evaluate().isNotEmpty,
    timeout: const Duration(minutes: 2),
    reason: 'the page to say why the camera cannot be reached',
  );
  await camera.act('range', {'on': true});
  await tapWhenShown(tester, retry);
  await _waitForState(tester, _onBluetooth);
}

/// The Finder opens the folder the shots were saved to. Last, as it comes in
/// front of the app.
Future<void> _folderInFinder(WidgetTester tester) async {
  await tapWhenShown(tester, const Key('sidebar-settings'));
  final media = Provided.of<MediaSaver>(
    tester.element(find.byKey(const Key('setting-show-folder'))),
  );
  final album = Provided.of<DownloadAlbum>(
    tester.element(find.byKey(const Key('setting-show-folder'))),
  );
  // Throws when the folder is not there or the Finder does not take it.
  await media.showFolder(SaveToAlbum(album.name));
}
