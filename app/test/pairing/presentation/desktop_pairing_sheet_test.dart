import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:gr_fake_camera/gr_fake_camera.dart';
import 'package:gr_protocol/gr_protocol.dart' show BleAdapterState;
import 'package:grphoto/src/connection/domain/camera_tab.dart';
import 'package:grphoto/src/connection/domain/connection_status.dart';
import 'package:grphoto/src/library/presentation/desktop_library_page.dart';
import 'package:grphoto/src/navigation/domain/desktop_navigation.dart';
import 'package:grphoto/src/shared/widgets/desktop_button.dart';
import 'package:grphoto/src/shared/window/desktop_window.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/test_app.dart';

const _serial = '1234567';
const _stillOn = 'The temporary Bluetooth setting is still on';
const _backAsTheyWere = 'Bluetooth settings are back as they were';

/// A camera on Execute Pairing by the time the Mac looks for it.
const _open = FakeCameraConfig(openExecutePairingOnScan: true);

Future<TestApp> _start(
  WidgetTester tester, {
  FakeCameraConfig config = _open,
  bool saved = false,
  FutureOr<void> Function(TestApp app)? before,
}) async {
  final app = (await tester.runAsync(() async {
    final app = await createTestApp(config: config, saveCamera: saved);
    app.models.settings.connectWhenNearby = false;
    await before?.call(app);
    return app;
  }))!;
  await app.pumpDesktop(tester);
  return app;
}

Finder _button(String key) => find.byKey(Key(key));

Future<void> _click(WidgetTester tester, String key) =>
    tapWhenReady(tester, _button(key));

Future<void> _page(WidgetTester tester, String page) =>
    pumpUntilFound(tester, find.byKey(Key('pairing-$page')));

/// From the welcome screen to the page about the camera's menu, with the
/// setting on.
Future<void> _untilReady(WidgetTester tester) async {
  await _click(tester, 'cameras-add');
  await _click(tester, 'pair-add-$_serial');
  await _click(tester, 'pairing-continue');
  await _page(tester, 'ready');
}

Future<void> _untilCode(WidgetTester tester) async {
  await _untilReady(tester);
  await _click(tester, 'pair-start');
  await _page(tester, 'code');
}

Future<void> _enterName(WidgetTester tester, String name) => tester.enterText(
  find.descendant(
    of: _button('pairing-done-name'),
    matching: find.byType(EditableText),
  ),
  name,
);

Future<AppExitResponse> _quit(WidgetTester tester) async {
  AppExitResponse? answer;
  unawaited(tester.binding.handleRequestAppExit().then((a) => answer = a));
  await pumpUntil(tester, () => answer != null, reason: 'the answer to quit');
  return answer!;
}

bool _enabled(WidgetTester tester, String key) =>
    tester.widget<DesktopButton>(_button(key)).onPressed != null;

void main() {
  testWidgets('pairs, says each step to a screen reader, saves the new name '
      'and opens the Library', (tester) async {
    final app = await _start(tester);
    await _untilReady(tester);
    expect(app.camera.holdsPairingSetting, isTrue);
    await _click(tester, 'pair-start');
    await _page(tester, 'code');
    expect(
      find.textContaining('click Connect here', findRichText: true),
      findsOneWidget,
    );
    app.camera.confirmPairing();
    await _page(tester, 'done');
    expect(app.camera.pairingSettingValue, isNull);
    expect(find.textContaining('settings are back'), findsOneWidget);
    expect(
      [for (final said in tester.takeAnnouncements()) said.message],
      containsAllInOrder([
        startsWith('Your Bluetooth devices will disconnect'),
        contains('macOS asks for an administrator password'),
        contains('Waiting for Bluetooth to come back'),
        startsWith('Open Execute Pairing on the camera'),
        startsWith('Connecting to GR IV'),
        contains('click Connect here'),
        startsWith('Putting Bluetooth back'),
        startsWith('GR IV is paired'),
      ]),
    );

    await _enterName(tester, 'Street');
    await _click(tester, 'pairing-done-button');
    await pumpUntil(
      tester,
      () => app.models.connection.tab == CameraTab.library,
      reason: 'the Library to need the camera',
    );
    expect(app.models.cameras.current!.name, 'Street');
    await pumpRounds(tester, 15);
    expect(find.byKey(const Key('pairing-done')), findsNothing);
    expect(find.byType(DesktopLibraryPage), findsOneWidget);
    expect(app.camera.wlanOn, isFalse);
    await app.dispose();
  }, variant: onMac);

  testWidgets('no click beside the sheet closes it; Esc turns the setting off '
      'first and says when it is', (tester) async {
    final app = await _start(tester);
    await _untilReady(tester);
    await tester.tapAt(const Offset(20, 400));
    await pumpRounds(tester, 10);
    expect(_button('pairing-ready'), findsOneWidget);
    expect(app.camera.holdsPairingSetting, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.text('Putting Bluetooth back'), findsOneWidget);
    // Nothing leaves before it is done.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await _page(tester, 'stopped');
    expect(app.camera.pairingSettingValue, isNull);
    expect(find.text(_backAsTheyWere), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await pumpUntil(
      tester,
      () => _button('pairing-stopped').evaluate().isEmpty,
      reason: 'the sheet to close',
    );
    expect(_button('cameras-add'), findsOneWidget);
    expect(app.models.cameras.cameras, isEmpty);
    await app.dispose();
  }, variant: onMac);

  testWidgets('cancelling while macOS asks waits for the answer and changes '
      'nothing', (tester) async {
    final app = await _start(
      tester,
      config: const FakeCameraConfig(
        openExecutePairingOnScan: true,
        approvalDelay: Duration(seconds: 3),
      ),
    );
    await _click(tester, 'cameras-add');
    await _click(tester, 'pair-add-$_serial');
    await _click(tester, 'pairing-continue');
    await pumpRounds(tester, 5);
    app.camera.pairingSettingOutcome = FakePairingSettingOutcome.decline;
    await _click(tester, 'pairing-cancel');
    expect(find.textContaining('click Cancel there'), findsOneWidget);
    await _page(tester, 'stopped');
    expect(find.text('Nothing was changed on this Mac.'), findsOneWidget);
    expect(find.text(_backAsTheyWere), findsNothing);
    await app.dispose();
  }, variant: onMac);

  testWidgets('cancelling while the camera waits for OK pairs nothing; the '
      'next try waits until the camera takes it', (tester) async {
    final app = await _start(tester);
    await _untilCode(tester);
    await _click(tester, 'pairing-cancel');
    await _page(tester, 'stopped');
    app.camera.confirmPairing();
    await pumpRounds(tester, 5);
    expect(app.models.cameras.cameras, isEmpty);
    expect(app.camera.pairingSettingValue, isNull);

    await _click(tester, 'pairing-try-again');
    app.camera.openExecutePairing();
    await _click(tester, 'pairing-continue');
    await _page(tester, 'ready');
    expect(find.textContaining('You can pair again in'), findsOneWidget);
    expect(_enabled(tester, 'pair-start'), isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(_button('pairing-ready'), findsOneWidget);

    await tester.pump(const Duration(seconds: 15));
    expect(find.textContaining('You can pair again in'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await _page(tester, 'code');
    app.camera.confirmPairing();
    await _page(tester, 'done');
    await app.dispose();
  }, variant: onMac);

  for (final (outcome, title, restored) in [
    (FakePairingSettingOutcome.decline, 'Pairing stopped', false),
    (
      FakePairingSettingOutcome.inUse,
      'GR Photo is pairing in another copy',
      false,
    ),
    (
      FakePairingSettingOutcome.notInEffect,
      "macOS didn't turn the setting on",
      true,
    ),
    (FakePairingSettingOutcome.bluetoothStaysOff, 'Bluetooth is off', true),
  ]) {
    testWidgets('when it comes to ${outcome.name}, says "$title" and tries '
        'again', (tester) async {
      final app = await _start(tester);
      app.camera.pairingSettingOutcome = outcome;
      await _click(tester, 'cameras-add');
      await _click(tester, 'pair-add-$_serial');
      await _click(tester, 'pairing-continue');
      await pumpUntil(
        tester,
        () => find.byKey(const Key('pairing-stopped')).evaluate().isNotEmpty,
        reason: 'the pairing to stop',
        // Bluetooth gets 20 s to come back.
        step: const Duration(milliseconds: 200),
      );
      expect(find.text(title), findsOneWidget);
      expect(
        find.text(_backAsTheyWere),
        restored ? findsOneWidget : findsNothing,
      );
      expect(app.camera.pairingSettingValue, isNull);

      app.camera.pairingSettingOutcome = FakePairingSettingOutcome.allow;
      await _click(tester, 'pairing-try-again');
      await _click(tester, 'pairing-continue');
      await _page(tester, 'ready');
      await app.dispose();
    }, variant: onMac);
  }

  testWidgets('a setting that runs out before the user pairs ends pairing', (
    tester,
  ) async {
    final app = await _start(tester);
    await _untilReady(tester);
    app.camera.endPairingSettingHold(restores: true);
    await _page(tester, 'stopped');
    expect(find.text('The temporary setting went off'), findsOneWidget);
    expect(find.text(_backAsTheyWere), findsOneWidget);
    await app.dispose();
  }, variant: onMac);

  testWidgets('a camera that refuses says what to do on it and in the macOS '
      'window', (tester) async {
    final app = await _start(tester);
    await _untilCode(tester);
    app.camera.rejectPairing();
    await _page(tester, 'stopped');
    for (final step in [
      'Reopen Execute Pairing on the camera',
      'Click Connect in the macOS window',
      'Press OK on the camera',
    ]) {
      expect(find.text(step), findsOneWidget);
    }
    expect(find.text('Paired this Mac before?'), findsOneWidget);
    expect(find.text(_backAsTheyWere), findsOneWidget);
    await app.dispose();
  }, variant: onMac);

  testWidgets('a setting that can’t be turned off is offered again, also with '
      'the camera paired', (tester) async {
    final app = await _start(tester);
    await _untilCode(tester);
    app.camera.pairingSettingOutcome = FakePairingSettingOutcome.notRestored;
    app.camera.confirmPairing();
    await _page(tester, 'done');
    expect(app.models.cameras.current?.serial, _serial);
    expect(find.text(_stillOn), findsOneWidget);

    await _click(tester, 'leftover-turn-off');
    // Not while macOS asks.
    expect(_enabled(tester, 'pairing-done-button'), isFalse);
    await _enterName(tester, 'Street');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(_button('pairing-done'), findsOneWidget);
    await pumpUntilFound(
      tester,
      find.textContaining('The setting is still on. Try again.'),
    );
    app.camera.pairingSettingOutcome = FakePairingSettingOutcome.allow;
    await _click(tester, 'leftover-turn-off');
    await pumpUntilFound(tester, find.text(_backAsTheyWere));
    expect(find.text(_stillOn), findsNothing);
    expect(app.camera.pairingSettingValue, isNull);
    await app.dispose();
  }, variant: onMac);

  testWidgets('a camera that does not answer the second connection is kept, '
      'with what to do', (tester) async {
    final app = await _start(tester);
    await _untilCode(tester);
    app.camera.confirmPairing();
    await _page(tester, 'finishing');
    await pumpUntilFound(tester, find.text('GR IV is paired'));
    app.camera.inRange = false;
    await _page(tester, 'done');
    expect(
      find.textContaining("couldn't connect to the camera again"),
      findsOne,
    );
    expect(app.models.cameras.current?.serial, _serial);
    await app.dispose();
  }, variant: onMac);

  testWidgets('quitting turns the setting off before the app ends', (
    tester,
  ) async {
    final app = await _start(tester);
    await _untilCode(tester);
    expect(app.camera.holdsPairingSetting, isTrue);
    expect(await _quit(tester), AppExitResponse.exit);
    expect(app.camera.pairingSettingValue, isNull);
    await app.dispose();
  }, variant: onMac);

  testWidgets('quitting is called off once when the setting can’t be turned '
      'off, and the window says so', (tester) async {
    final app = await _start(tester);
    await _untilReady(tester);
    app.camera.pairingSettingOutcome = FakePairingSettingOutcome.notRestored;
    app.desktopWindow!.actions.clear();
    expect(await _quit(tester), AppExitResponse.cancel);
    expect(app.desktopWindow!.actions, contains(WindowAction.show));
    await pumpUntilFound(tester, find.text(_stillOn));
    expect(await _quit(tester), AppExitResponse.exit);
    await app.dispose();
  }, variant: onMac);

  testWidgets('quitting once the camera is paired keeps it and does not '
      'connect to it', (tester) async {
    final app = await _start(tester);
    await _untilCode(tester);
    app.camera.confirmPairing();
    await _page(tester, 'finishing');
    await pumpUntilFound(tester, find.text('GR IV is paired'));
    final connection = app.models.connection;
    final seen = <ConnectionStatus>{};
    void note() => seen.add(connection.status);
    connection.addListener(note);
    expect(await _quit(tester), AppExitResponse.exit);
    connection.removeListener(note);
    expect(app.models.cameras.current?.serial, _serial);
    expect(app.camera.pairingSettingValue, isNull);
    expect(seen, isNot(contains(ConnectionStatus.connecting)));
    await app.dispose();
  }, variant: onMac);

  testWidgets('a camera that can’t be written to disk still ends pairing, and '
      'the app can quit', (tester) async {
    final app = await _start(tester);
    await _untilCode(tester);
    await tester.runAsync(
      () =>
          Directory('${app.models.services.dataDir.path}/cameras.json')
              .create(),
    );
    app.camera.confirmPairing();
    await _page(tester, 'done');
    expect(app.models.cameras.current?.serial, _serial);
    await _enterName(tester, 'Street');
    expect(await _quit(tester), AppExitResponse.exit);
    await app.dispose();
  }, variant: onMac);

  testWidgets('a killed root process says that the setting is still on, not '
      'that it went off', (tester) async {
    final app = await _start(tester);
    await _untilReady(tester);
    app.camera
      ..pairingSettingOutcome = FakePairingSettingOutcome.notRestored
      ..endPairingSettingHold(restores: false);
    await _page(tester, 'stopped');
    expect(find.text('Pairing stopped'), findsOneWidget);
    expect(find.text(_stillOn), findsOneWidget);
    expect(find.text('The temporary setting went off'), findsNothing);
    await app.dispose();
  }, variant: onMac);

  testWidgets('a camera whose code is typed on the Mac has no button to click '
      'before that', (tester) async {
    final app = await _start(
      tester,
      config: const FakeCameraConfig(
        model: 'RICOH GR III',
        openExecutePairingOnScan: true,
      ),
    );
    await _untilCode(tester);
    app.camera.rejectPairing();
    await _page(tester, 'stopped');
    expect(find.text("Enter the camera's code on this Mac"), findsOneWidget);
    expect(find.textContaining('Click Connect'), findsNothing);
    await app.dispose();
  }, variant: onMac);

  testWidgets('a step that is over at once stays long enough to be read', (
    tester,
  ) async {
    final app = await _start(
      tester,
      config: const FakeCameraConfig(
        openExecutePairingOnScan: true,
        approvalDelay: Duration.zero,
      ),
    );
    app.camera.pairingSettingOutcome = FakePairingSettingOutcome.decline;
    await _click(tester, 'cameras-add');
    await _click(tester, 'pair-add-$_serial');
    await _click(tester, 'pairing-continue');
    await pumpRounds(tester, 25);
    expect(_button('pairing-turningOn'), findsOneWidget);
    await _page(tester, 'stopped');
    await app.dispose();
  }, variant: onMac);

  testWidgets('looks for cameras by itself once Bluetooth is on', (
    tester,
  ) async {
    final app = await _start(tester);
    app.camera.adapterState = BleAdapterState.poweredOff;
    await _click(tester, 'cameras-add');
    await pumpUntilFound(
      tester,
      find.text('Turn on Bluetooth on this Mac, then try again.'),
    );
    app.camera.adapterState = BleAdapterState.poweredOn;
    await pumpUntilFound(tester, _button('pair-add-$_serial'));
    await app.dispose();
  }, variant: onMac);

  testWidgets('without the permission says where System Settings has it', (
    tester,
  ) async {
    final app = await _start(tester);
    app.bluetoothPermission = false;
    await _click(tester, 'cameras-add');
    await pumpUntilFound(tester, find.textContaining('Privacy & Security'));
    app.bluetoothPermission = true;
    await _click(tester, 'pairing-retry');
    await pumpUntilFound(tester, _button('pair-add-$_serial'));
    await app.dispose();
  }, variant: onMac);

  testWidgets('a camera added before says what to delete first, and its link '
      'returns when nothing was paired', (tester) async {
    final app = await _start(
      tester,
      config: const FakeCameraConfig(bonded: true),
      saved: true,
    );
    app.models.desktopNavigation.show(DesktopPage.settings);
    unawaited(app.models.connection.connect());
    bool linked() => app.models.connection.status == ConnectionStatus.bluetooth;
    await pumpUntil(tester, linked, reason: 'the link');
    await _click(tester, 'sidebar-add-camera');
    await pumpUntilFound(tester, find.textContaining('Paired with GR Photo'));
    await _click(tester, 'pair-add-$_serial');
    expect(find.text('Paired this Mac before?'), findsOneWidget);
    await _click(tester, 'pairing-continue');
    await _page(tester, 'ready');
    expect(app.models.connection.status, ConnectionStatus.offline);
    await _click(tester, 'pairing-cancel');
    await _click(tester, 'pairing-close');
    await pumpUntil(tester, linked, reason: 'the link to return');
    await app.dispose();
  }, variant: onMac);

  testWidgets('a camera that no longer knows the Mac is paired again in the '
      'sheet', (tester) async {
    final app = await _start(tester, saved: true);
    await _click(tester, 'sidebar-camera-$_serial');
    unawaited(app.models.connection.connect());
    await _click(tester, 'connect-pair-again');
    await _page(tester, 'find');
    await app.dispose();
  }, variant: onMac);

  group('a setting left on by an app that was killed', () {
    const left = FakeCameraConfig(
      openExecutePairingOnScan: true,
      bonded: true,
      pairingSettingLeftOn: true,
    );

    testWidgets('is offered at launch over the page shown, and again before '
        'another pairing', (tester) async {
      final app = await _start(tester, config: left, saved: true);
      await pumpUntilFound(tester, _button('leftover-setting'));
      await _click(tester, 'leftover-later');
      await _click(tester, 'sidebar-add-camera');
      await _click(tester, 'leftover-turn-off');
      await pumpUntilFound(tester, find.text(_backAsTheyWere));
      expect(app.camera.pairingSettingValue, isNull);
      await pumpUntilFound(tester, _button('pair-add-$_serial'));
      await app.dispose();
    }, variant: onMac);

    testWidgets('turned off after a declined pairing lets the earlier link '
        'return', (tester) async {
      final app = await _start(tester, config: left, saved: true);
      app.models.desktopNavigation.show(DesktopPage.settings);
      await _click(tester, 'leftover-later');
      unawaited(app.models.connection.connect());
      bool linked() =>
          app.models.connection.status == ConnectionStatus.bluetooth;
      await pumpUntil(tester, linked, reason: 'the link');
      await _click(tester, 'sidebar-add-camera');
      await _click(tester, 'leftover-later');
      await _click(tester, 'pair-add-$_serial');
      app.camera.pairingSettingOutcome = FakePairingSettingOutcome.decline;
      await _click(tester, 'pairing-continue');
      await _page(tester, 'stopped');
      app.camera.pairingSettingOutcome = FakePairingSettingOutcome.allow;
      await _click(tester, 'leftover-turn-off');
      await pumpUntilFound(tester, find.text(_backAsTheyWere));
      await tester.tap(_button('pairing-close'));
      await pumpUntil(tester, linked, reason: 'the link to return');
      await app.dispose();
    }, variant: onMac);

    testWidgets('stays offered when macOS gets no approval', (tester) async {
      final app = await _start(tester, config: left, saved: true);
      app.camera.pairingSettingOutcome = FakePairingSettingOutcome.decline;
      await _click(tester, 'leftover-turn-off');
      // Later is no way out while macOS asks.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await pumpUntilFound(
        tester,
        find.textContaining('The setting is still on. Try again.'),
      );
      expect(app.camera.pairingSettingValue, isNotNull);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await pumpUntil(
        tester,
        () => _button('leftover-setting').evaluate().isEmpty,
        reason: 'the sheet to close',
      );
      await app.dispose();
    }, variant: onMac);
  });
}
