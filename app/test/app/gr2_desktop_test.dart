import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:gr_camera/src/platform/wifi_control.dart'
    show WifiJoinException;
import 'package:grphoto/src/cameras/domain/saved_camera.dart';
import 'package:grphoto/src/connection/domain/connection_status.dart';
import 'package:grphoto/src/connection/domain/unused_wifi.dart';
import 'package:grphoto/src/navigation/domain/desktop_navigation.dart';
import 'package:grphoto/src/shared/window/desktop_window.dart';
import 'package:material_ui/material_ui.dart';

import '../support/gr2_test_app.dart';
import '../support/test_app.dart';

const _ssid = 'RICOH_005301';
const _password = '5E005301';
const _serial = '1234567';

Finder _key(String key) => find.byKey(Key(key)).hitTestable();

Future<void> _click(WidgetTester tester, String key) =>
    tapWhenReady(tester, _key(key));

Future<void> _until(
  WidgetTester tester,
  Gr2TestApp app,
  ConnectionStatus status,
) => pumpUntil(
  tester,
  () => app.models.connection.status == status,
  reason: '$status',
);

/// Long enough for a dialog to come or go, or a join to start by itself.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// A Mac with a GR II saved, connected to it from its page.
Future<Gr2TestApp> _connected(WidgetTester tester) async {
  final app = await Gr2TestApp.create(tester, saveGr2: true);
  await app.pumpApp(tester);
  await app.models.desktopNavigation.showCamera(_serial);
  await _click(tester, 'camera-wifi-connect');
  await _until(tester, app, ConnectionStatus.connected);
  return app;
}

Future<void> _fillIn(WidgetTester tester) async {
  await _click(tester, 'cameras-add');
  await _click(tester, 'pairing-add-gr2');
  await pumpUntilFound(tester, _key('wifi-setup-ssid'));
  await tester.enterText(find.byKey(const Key('wifi-setup-ssid')), _ssid);
  await tester.enterText(
    find.byKey(const Key('wifi-setup-password')),
    _password,
  );
  await tester.pump();
}

void main() {
  for (final size in const [Size(1280, 800), Size(960, 640)]) {
    testWidgets('a GR II is added from one page, which keeps its height and '
        'what was typed when joining fails, at ${size.width.toInt()} wide', (
      tester,
    ) async {
      final app = await Gr2TestApp.create(tester, window: size);
      try {
        await app.pumpApp(tester);
        await _fillIn(tester);
        expect(find.byKey(const Key('experimental-badge')), findsWidgets);
        final sheet = find.byKey(const Key('wifi-setup-credentials'));
        final height = tester.getSize(sheet).height;
        expect(_key('wifi-setup-connect'), findsOneWidget);

        app.wifi
          ..hold = Completer()
          ..error = const WifiJoinException('refused', 'no');
        await _click(tester, 'wifi-setup-connect');
        await pumpUntilFound(tester, _key('wifi-setup-progress'));
        expect(tester.getSize(sheet).height, height);
        app.wifi.hold!.complete();
        await pumpUntilFound(tester, _key('wifi-setup-error-joinFailed'));
        expect(tester.getSize(sheet).height, height);
        expect(find.text(_ssid), findsOneWidget);
        expect(app.models.cameras.cameras, isEmpty);

        app.wifi
          ..hold = null
          ..error = null;
        await _click(tester, 'wifi-setup-connect');
        await pumpUntilFound(tester, _key('wifi-setup-done'));
        await tester.enterText(
          find.byKey(const Key('wifi-setup-done-name')),
          'Pocket',
        );
        await _click(tester, 'wifi-setup-open-library');
        await _until(tester, app, ConnectionStatus.connected);
        await pumpUntil(
          tester,
          () => app.models.cameras.current?.name == 'Pocket',
          reason: 'the name saved',
        );
        expect(app.models.desktopNavigation.page, DesktopPage.library);
      } finally {
        await app.dispose(tester);
      }
    }, variant: onMac);
  }

  testWidgets('Esc in a field stops a join and then closes the sheet, and Back '
      'returns to the cameras nearby', (tester) async {
    final app = await Gr2TestApp.create(tester);
    try {
      await app.pumpApp(tester);
      await _fillIn(tester);
      app.wifi.hold = Completer();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await pumpUntilFound(tester, _key('wifi-setup-progress'));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      app.wifi.hold!.complete();
      await pumpUntil(
        tester,
        () => find.byKey(const Key('wifi-setup-progress')).evaluate().isEmpty,
        reason: 'the join stopped',
      );
      await _settle(tester);
      expect(app.wifi.joined, isFalse);
      expect(app.models.cameras.cameras, isEmpty);

      await _click(tester, 'wifi-setup-back');
      await pumpUntilFound(tester, _key('pairing-add-gr2'));
      await _click(tester, 'pairing-add-gr2');
      await pumpUntilFound(tester, _key('wifi-setup-ssid'));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await _settle(tester);
      expect(find.byKey(const Key('wifi-setup-ssid')), findsNothing);
    } finally {
      await app.dispose(tester);
    }
  }, variant: onMac);

  testWidgets('only Connect joins the Wi-Fi of a GR II, not opening a page or '
      'choosing the camera', (tester) async {
    final app = await Gr2TestApp.create(tester, saveGr2: true);
    try {
      final cameras = app.models.cameras;
      await tester.runAsync(() async {
        await cameras.add(
          SavedCamera(
            paired: const GrPairedCamera(
              deviceId: '00:00:5E:00:53:01',
              serialNumber: '7654321',
              modelName: 'RICOH GR IIIx',
            ),
            name: 'Street',
            pairedAt: DateTime(2026),
          ),
        );
      });
      await app.pumpApp(tester);
      await _click(tester, 'sidebar-camera-$_serial');
      await pumpUntil(
        tester,
        () => cameras.current?.serial == _serial,
        reason: 'the GR II chosen',
      );
      for (final page in [DesktopPage.library, DesktopPage.shoot]) {
        app.models.desktopNavigation.show(page);
        await _settle(tester);
        expect(_key('page-connect'), findsOneWidget, reason: '$page');
        expect(app.wifi.joins, isEmpty, reason: '$page');
      }

      await _click(tester, 'page-connect');
      await _until(tester, app, ConnectionStatus.connected);
      expect(app.wifi.joins, [_ssid]);

      await _click(tester, 'sidebar-camera-7654321');
      await _click(tester, 'leave-wifi-only-cancel');
      await _settle(tester);
      expect(app.models.connection.status, ConnectionStatus.connected);
      expect(cameras.current?.serial, _serial);

      await _click(tester, 'sidebar-camera-7654321');
      await _click(tester, 'leave-wifi-only-turn-off');
      await pumpUntil(
        tester,
        () =>
            cameras.current?.serial == '7654321' &&
            app.models.connection.status != ConnectionStatus.offline,
        reason: 'the other camera chosen and linking',
      );
      expect(app.server.finishCalls, 1);
    } finally {
      await app.dispose(tester);
    }
  }, variant: onMac);

  testWidgets('a GR II that refuses to turn off keeps the window open', (
    tester,
  ) async {
    final app = await _connected(tester);
    try {
      app.server.refusesPowerOff = true;
      final window = app.desktopWindow!;
      window.closeRequests.add();
      await _click(tester, 'leave-wifi-only-turn-off');
      await pumpUntilFound(tester, find.textContaining("Couldn't turn"));
      await _settle(tester);
      expect(window.actions, isNot(contains(WindowAction.close)));
      expect(app.models.connection.status, ConnectionStatus.connected);
    } finally {
      await app.dispose(tester);
    }
  }, variant: onMac);

  testWidgets('disconnecting asks whether to turn the GR II off: Cancel stays '
      'connected, Turn off turns it off', (tester) async {
    final app = await _connected(tester);
    try {
      expect(find.byKey(const Key('camera-bluetooth')), findsNothing);
      await _click(tester, 'camera-wifi-disconnect');
      await _click(tester, 'leave-wifi-only-cancel');
      await _settle(tester);
      expect(app.models.connection.status, ConnectionStatus.connected);
      expect(app.server.finishCalls, 0);

      await _click(tester, 'sidebar-disconnect-wifi');
      await _click(tester, 'leave-wifi-only-turn-off');
      await _until(tester, app, ConnectionStatus.offline);
      expect(app.server.finishCalls, 1);
      expect(app.wifi.joined, isFalse);
      await pumpUntilFound(tester, _key('camera-wifi-hint'));
      expect(find.byKey(const Key('camera-power')), findsNothing);
    } finally {
      await app.dispose(tester);
    }
  }, variant: onMac);

  testWidgets('Leave it on disconnects without turning the GR II off', (
    tester,
  ) async {
    final app = await _connected(tester);
    try {
      await _click(tester, 'camera-wifi-disconnect');
      await _click(tester, 'leave-wifi-only-leave-on');
      await _until(tester, app, ConnectionStatus.offline);
      await pumpUntil(tester, () => !app.wifi.joined, reason: 'Wi-Fi left');
      await _settle(tester);
      expect(app.server.finishCalls, 0);
      expect(app.wifi.joins, [_ssid]);

      app.reportNetwork(
        const ComputerNetwork(staysOnline: false, stillOnCamera: true),
      );
      await pumpUntilFound(
        tester,
        find.textContaining('Hold the Effect button on the GR II'),
      );
    } finally {
      await app.dispose(tester);
    }
  }, variant: onMac);

  testWidgets('closing the window asks the same, and Cancel keeps it open', (
    tester,
  ) async {
    final app = await _connected(tester);
    try {
      final window = app.desktopWindow!;
      window.closeRequests.add();
      await _click(tester, 'leave-wifi-only-cancel');
      await _settle(tester);
      expect(window.actions, isNot(contains(WindowAction.close)));
      expect(app.models.connection.status, ConnectionStatus.connected);

      window.closeRequests.add();
      await _click(tester, 'leave-wifi-only-turn-off');
      await pumpUntil(tester, () => window.closed.value, reason: 'closed');
      expect(app.server.finishCalls, 1);
    } finally {
      await app.dispose(tester);
    }
  }, variant: onMac);

  testWidgets('a GR II not used for a while is turned off, as the Mac would '
      'stay on its Wi-Fi', (tester) async {
    final app = await _connected(tester);
    try {
      const unused = UnusedFor(Duration(minutes: 5));
      unawaited(app.models.connection.leaveUnusedWifi(unused));
      await pumpUntil(
        tester,
        () => app.models.connection.unusedWifiLeft == unused,
        reason: 'why it is not connected',
      );
      expect(app.models.connection.status, ConnectionStatus.offline);
      expect(app.server.finishCalls, 1);
    } finally {
      await app.dispose(tester);
    }
  }, variant: onMac);

  testWidgets('Shoot has live view alone, with the white balance and without '
      'what needs Bluetooth', (tester) async {
    final app = await _connected(tester);
    try {
      app.models.desktopNavigation.show(DesktopPage.shoot);
      await pumpUntilFound(tester, _key('live-picture'));
      expect(find.text('Remote'), findsNothing);
      expect(find.byKey(const Key('shoot-drive')), findsNothing);
      expect(find.byKey(const Key('shoot-timer')), findsNothing);
      expect(find.byKey(const Key('shoot-option-WBMode')), findsOneWidget);

      await _click(tester, 'live-picture');
      await _click(tester, 'live-af-locked');
      await pumpUntil(
        tester,
        () => app.server.focusUnlockCalls == 1,
        reason: 'the focus unlocked',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await pumpUntil(
        tester,
        () => app.server.shootCalls == 1,
        reason: 'the shutter',
      );
    } finally {
      await app.dispose(tester);
    }
  }, variant: onMac);
}
