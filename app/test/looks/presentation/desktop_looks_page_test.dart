import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:gr_fake_camera/gr_fake_camera.dart';
import 'package:grphoto/src/connection/domain/connection_status.dart';
import 'package:grphoto/src/looks/domain/saved_look.dart';
import 'package:grphoto/src/looks/presentation/desktop_looks_page.dart';
import 'package:grphoto/src/looks/presentation/look_compare.dart';
import 'package:grphoto/src/navigation/domain/desktop_navigation.dart';
import 'package:grphoto/src/shared/window/desktop_window.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/test_app.dart';

/// The desktop window on Looks, with the camera linked ([connect]) and one
/// saved look, Plain, which no slot holds.
Future<TestApp> _open(
  WidgetTester tester, {
  String model = 'RICOH GR IV',
  Size size = const Size(1280, 800),
  String? language,
  bool connect = true,
  bool poweredOn = true,
}) async {
  final app = (await tester.runAsync(() async {
    final app = await createTestApp(
      config: FakeCameraConfig(
        bonded: true,
        model: model,
        poweredOn: poweredOn,
      ),
      saveCamera: true,
    );
    app.models.settings
      ..connectWhenNearby = false
      ..languageTag = language;
    await app.models.looks.add(
      name: 'Plain',
      data: Look.onBase(LookBase.vivid)
          .withValue(LookParameter.contrast, 1)
          .toBytes(),
    );
    return app;
  }))!;
  await app.pumpDesktop(tester, size: size);
  app.models.desktopNavigation.show(DesktopPage.looks);
  await pumpUntilFound(tester, find.byKey(const Key('looks-new')));
  if (connect && find.byKey(_connect).evaluate().isNotEmpty) {
    await tapWhenReady(tester, find.byKey(_connect));
  }
  return app;
}

const _connect = Key('looks-connect');

Future<void> _slotsRead(WidgetTester tester, TestApp app) => pumpUntilFound(
  tester,
  find.descendant(
    of: find.byKey(const Key('looks-slot-1')),
    matching: find.text(app.camera.lookSlot(1).name),
  ),
);

SavedLook _plain(TestApp app) => app.models.looks.looks.single;

Finder _card(TestApp app) => find.byKey(ValueKey('look:${_plain(app).id}'));

Future<void> _click(WidgetTester tester, String key) =>
    tapWhenReady(tester, find.byKey(Key(key)));

/// Presses Tab until the focus is in [control].
Future<void> _tabTo(WidgetTester tester, Finder control) async {
  final element = tester.element(control);
  bool focused() {
    var found = false;
    FocusManager.instance.primaryFocus?.context?.visitAncestorElements((e) {
      found = identical(e, element);
      return !found;
    });
    return found;
  }

  for (var i = 0; i < 60; i++) {
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    if (focused()) return;
  }
  fail('Tab does not get to $control');
}

Future<void> _openPlain(WidgetTester tester, TestApp app) async {
  await tapWhenReady(tester, _card(app));
  await pumpUntilFound(tester, find.byKey(const Key('look-editor')));
}

int _contrast(TestApp app) =>
    _plain(app).look!.valueOf(LookParameter.contrast)!;

Finder _slider(LookParameter parameter) => find.descendant(
  of: find.byKey(ValueKey('look-param:${parameter.name}')),
  matching: find.byType(Slider),
);

double _value(WidgetTester tester, LookParameter parameter) =>
    tester.widget<Slider>(_slider(parameter)).value;

void main() {
  testWidgets('a look dragged onto a slot is loaded into it once the user '
      'agrees', (tester) async {
    final app = await _open(tester);
    await _slotsRead(tester, app);
    final before = app.camera.lookSlot(2).name;

    Future<void> drag() async {
      final pointer = await tester.startGesture(
        tester.getCenter(_card(app)),
        kind: PointerDeviceKind.mouse,
      );
      await pointer.moveBy(const Offset(0, -20));
      await tester.pump();
      await pointer.moveTo(
        tester.getCenter(find.byKey(const Key('looks-slot-2'))),
      );
      await tester.pump();
      await pointer.up();
      await pumpRounds(tester, 5);
    }

    await drag();
    await tapWhenReady(tester, find.text('Cancel'));
    await pumpRounds(tester, 5);
    expect(app.camera.lookSlot(2).name, before);

    await drag();
    await _click(tester, 'looks-load-confirm');
    await pumpUntil(
      tester,
      () => app.camera.lookSlot(2).name == 'Plain',
      reason: 'the look on the camera',
    );
    await pumpUntilFound(
      tester,
      find.descendant(of: _card(app), matching: find.text('In C2')),
    );
    await app.dispose();
  }, variant: onMac);

  testWidgets('a look the camera refuses is said not to be loaded', (
    tester,
  ) async {
    final app = await _open(tester);
    await _slotsRead(tester, app);
    // The camera's sliders end at 4.
    await tester.runAsync(
      () => app.models.looks.update(
        _plain(app).copyWith(
          data: _plain(app).look!
              .withValue(LookParameter.contrast, 5)
              .toBytes(),
        ),
      ),
    );
    await _click(tester, 'look-menu:${_plain(app).id}');
    await _click(tester, 'look-load-2');
    await _click(tester, 'looks-load-confirm');
    await pumpUntilFound(
      tester,
      find.textContaining("The camera didn't take the look into C2"),
    );
    expect(app.camera.lookSlot(2).name, isNot('Plain'));
    await app.dispose();
  }, variant: onMac);

  testWidgets('a click that moves a little opens the look; one with Ctrl '
      'opens its menu', (tester) async {
    final app = await _open(tester);
    await _slotsRead(tester, app);
    Future<void> click() async {
      final pointer = await tester.startGesture(
        tester.getCenter(_card(app)),
        kind: PointerDeviceKind.mouse,
      );
      await pointer.moveBy(const Offset(2, 1.5));
      await pointer.up();
      await pumpRounds(tester, 5);
    }

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await click();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(find.byKey(const Key('look-rename')), findsOneWidget);
    expect(find.byKey(const Key('look-editor')), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await pumpRounds(tester, 5);

    await click();
    expect(find.byKey(const Key('look-editor')), findsOneWidget);
    await app.dispose();
  }, variant: onMac);

  testWidgets('a look is loaded and deleted with the keyboard alone', (
    tester,
  ) async {
    final app = await _open(tester);
    await _slotsRead(tester, app);
    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await pumpRounds(tester, 5);
    }

    Future<void> choose({required int down, required String confirm}) async {
      await _tabTo(tester, find.byKey(Key('look-menu:${_plain(app).id}')));
      await press(LogicalKeyboardKey.enter);
      for (var i = 0; i < down; i++) {
        await press(LogicalKeyboardKey.arrowDown);
      }
      await press(LogicalKeyboardKey.enter);
      await _tabTo(tester, find.byKey(Key(confirm)));
      await press(LogicalKeyboardKey.enter);
    }

    // Edit, C1, C2, C3, Rename, Delete.
    await choose(down: 3, confirm: 'looks-load-confirm');
    await pumpUntil(
      tester,
      () => app.camera.lookSlot(3).name == 'Plain',
      reason: 'the look on the camera',
    );
    await pumpRounds(tester, 10);
    await choose(down: 5, confirm: 'looks-delete-confirm');
    await pumpUntil(
      tester,
      () => app.models.looks.looks.isEmpty,
      reason: 'the look deleted',
    );
    await app.dispose();
  }, variant: onMac);

  testWidgets('Looks leaves the camera alone until asked, with the saved looks '
      'to edit, and lets go of it again', (tester) async {
    final app = await _open(tester, connect: false);
    final connection = app.models.connection;
    await pumpRounds(tester, 10);
    expect(connection.status, ConnectionStatus.offline);
    expect(find.byKey(const Key('looks-slot-1')), findsNothing);
    await _openPlain(tester, app);
    await _click(tester, 'look-base-next');
    await _click(tester, 'look-save');
    await pumpUntil(
      tester,
      () => _plain(app).look!.base != LookBase.vivid,
      reason: 'the look saved',
    );
    await pumpRounds(tester, 5);
    await _click(tester, 'look-editor-back');
    expect(connection.status, ConnectionStatus.offline);

    await _click(tester, 'looks-connect');
    await _slotsRead(tester, app);
    expect(connection.status, ConnectionStatus.bluetooth);
    await _click(tester, 'looks-disconnect');
    await pumpUntilFound(tester, find.byKey(_connect));
    expect(connection.status, ConnectionStatus.offline);
    expect(_card(app), findsOneWidget);
    await app.dispose();
  }, variant: onMac);

  testWidgets('a linked camera that is off is turned on for its slots only '
      'when asked', (tester) async {
    final app = await _open(tester, connect: false, poweredOn: false);
    final connection = app.models.connection;
    unawaited(connection.connectTo('1234567'));
    await pumpUntil(
      tester,
      () => connection.status == ConnectionStatus.bluetooth,
      reason: 'linked',
    );
    await pumpRounds(tester, 10);
    expect(connection.cameraOff, isTrue);
    await _click(tester, 'looks-connect');
    await _slotsRead(tester, app);
    expect(connection.cameraOff, isFalse);
    await app.dispose();
  }, variant: onMac);

  testWidgets('loading a look without the camera connects first and then asks '
      'for the slot', (tester) async {
    final app = await _open(tester, connect: false);
    await _click(tester, 'look-menu:${_plain(app).id}');
    await _click(tester, 'look-load-ask');
    await _click(tester, 'look-load-connect');
    await _click(tester, 'look-load-slot-2');
    await _click(tester, 'looks-load-confirm');
    await pumpUntil(
      tester,
      () => app.camera.lookSlot(2).name == 'Plain',
      reason: 'the look on the camera',
    );
    await app.dispose();
  }, variant: onMac);

  Future<void> dropOnBar(WidgetTester tester, TestApp app) async {
    final pointer = await tester.startGesture(
      tester.getCenter(_card(app)),
      kind: PointerDeviceKind.mouse,
    );
    await pointer.moveBy(const Offset(0, -20));
    await tester.pump();
    await pointer.moveTo(
      tester.getCenter(find.byKey(const Key('looks-camera'))),
    );
    await tester.pump();
    await pointer.up();
    await tester.pump(const Duration(milliseconds: 50));
    expect(app.models.connection.status, ConnectionStatus.connecting);
  }

  testWidgets('a look dropped on the camera’s bar connects at once, and is '
      'loaded into the slot chosen', (tester) async {
    final app = await _open(tester, connect: false);
    await dropOnBar(tester, app);
    await _click(tester, 'look-load-slot-2');
    await _click(tester, 'looks-load-confirm');
    await pumpUntil(
      tester,
      () => app.camera.lookSlot(2).name == 'Plain',
      reason: 'the look on the camera',
    );
    await app.dispose();
  }, variant: onMac);

  testWidgets('cancelling a look dropped on the camera’s bar stops '
      'connecting', (tester) async {
    final app = await _open(tester, connect: false);
    await dropOnBar(tester, app);
    await tapWhenReady(tester, find.text('Cancel').last);
    await pumpRounds(tester, 10);
    expect(app.models.connection.status, ConnectionStatus.offline);
    expect(find.byKey(_connect).hitTestable(), findsOneWidget);
    await app.dispose();
  }, variant: onMac);

  testWidgets('a camera without slots leaves only the saved looks', (
    tester,
  ) async {
    final app = await _open(tester, model: 'RICOH GR III');
    await pumpUntilFound(tester, _card(app));
    expect(find.text('On the camera'), findsNothing);
    expect(find.textContaining('Drag a look'), findsNothing);
    await tester.tapAt(
      tester.getCenter(_card(app)),
      buttons: kSecondaryMouseButton,
    );
    await pumpRounds(tester, 5);
    expect(find.byKey(const Key('look-rename')), findsOneWidget);
    expect(find.byKey(const Key('look-load-1')), findsNothing);
    await app.dispose();
  }, variant: onMac);

  group('unsaved changes', () {
    /// Each way to leave, and what is there once left.
    final ways =
        <String, (Future<void> Function(WidgetTester, TestApp), Finder)>{
          'Back': (
            (tester, _) => _click(tester, 'look-editor-back'),
            find.byKey(const Key('looks-new')),
          ),
          'Esc': (
            (tester, _) => tester.sendKeyEvent(LogicalKeyboardKey.escape),
            find.byKey(const Key('looks-new')),
          ),
          'the sidebar': (
            (tester, _) => _click(tester, 'sidebar-settings'),
            find.byKey(const Key('looks-new')),
          ),
          'the menu bar': (
            (tester, app) async =>
                app.models.desktopNavigation.show(DesktopPage.settings),
            find.byKey(const Key('looks-new')),
          ),
        };

    for (final MapEntry(key: way, value: (leave, left)) in ways.entries) {
      testWidgets('are asked about when leaving with $way', (tester) async {
        final app = await _open(tester);
        Future<void> leaveAnd(String? answer) async {
          await leave(tester, app);
          await pumpUntilFound(tester, find.byKey(const Key('look-leave')));
          await (answer == null
              ? tapWhenReady(tester, find.text('Cancel'))
              : _click(tester, answer));
          await pumpUntil(
            tester,
            () => find.byKey(const Key('look-leave')).evaluate().isEmpty,
            reason: 'the question answered',
          );
          await pumpRounds(tester, 5);
        }

        Future<void> change() async {
          app.models.desktopNavigation.show(DesktopPage.looks);
          await _openPlain(tester, app);
          await tester.tap(_slider(LookParameter.saturation));
          await _click(tester, 'look-base-next');
          await pumpRounds(tester, 5);
        }

        await change();
        await leaveAnd(null);
        expect(find.byKey(const Key('look-editor')), findsOneWidget);
        expect(app.models.desktopNavigation.page, DesktopPage.looks);

        await leaveAnd('look-leave-discard');
        expect(find.byKey(const Key('look-editor')), findsNothing);
        expect(_plain(app).look!.base, LookBase.vivid);

        await change();
        await leaveAnd('look-leave-save');
        await pumpUntil(
          tester,
          () => _plain(app).look!.base != LookBase.vivid,
          reason: 'the look saved',
        );
        await pumpRounds(tester, 5);
        app.models.desktopNavigation.show(DesktopPage.looks);
        await pumpUntilFound(tester, left);
        await app.dispose();
      }, variant: onMac);
    }

    testWidgets('are asked about on quitting; a new look nobody touched is '
        'not', (tester) async {
      final app = await _open(tester);
      await _click(tester, 'looks-new');
      await pumpUntilFound(tester, find.byKey(const Key('look-editor')));
      expect(await quitWhenReady(tester), AppExitResponse.exit);

      await _click(tester, 'look-base-next');
      final asked = app.desktopWindow!.actions;
      expect(asked, isNot(contains(WindowAction.show)));
      asked.clear();
      final quit = tester.binding.handleRequestAppExit();
      await pumpUntilFound(tester, find.byKey(const Key('look-leave')));
      // The window can be minimised, and macOS waits for the answer.
      expect(asked, [WindowAction.show]);
      await _click(tester, 'look-leave-save');
      // It has no name yet. Not giving one is staying.
      await pumpUntilFound(tester, find.byKey(const Key('looks-name-field')));
      await tapWhenReady(tester, find.text('Cancel'));
      await pumpRounds(tester, 5);
      expect(await quit, AppExitResponse.cancel);
      expect(asked.last, WindowAction.quitAnswered);
      expect(find.byKey(const Key('look-editor')), findsOneWidget);
      await app.dispose();
    }, variant: onMac);
  });

  testWidgets('a parameter moves with the arrow keys, goes back to 0 on a '
      'double click, and Cmd-S saves', (tester) async {
    final app = await _open(tester);
    await _openPlain(tester, app);
    expect(_value(tester, LookParameter.contrast), 1);

    await _tabTo(tester, _slider(LookParameter.contrast));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(_value(tester, LookParameter.contrast), 2);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await pumpUntil(
      tester,
      () => _contrast(app) == 2,
      reason: 'the look saved',
    );

    // At the end of the track, where a single click takes it.
    final end =
        tester.getRect(_slider(LookParameter.contrast)).centerRight -
        const Offset(10, 0);
    await tester.tapAt(end);
    await tester.pump(const Duration(milliseconds: 80));
    expect(_value(tester, LookParameter.contrast), 4);
    await tester.tapAt(end);
    await tester.pump();
    expect(_value(tester, LookParameter.contrast), 0);
    await app.dispose();
  }, variant: onMac);

  testWidgets('the divider and the swapped picture work with the keyboard', (
    tester,
  ) async {
    final app = await _open(tester);
    await _openPlain(tester, app);
    final slide = find.byKey(const Key('look-compare-slide'));
    await pumpUntilFound(tester, slide);
    double split() {
      final value = tester.getSemantics(slide).value;
      return double.parse(value.replaceAll('%', ''));
    }

    final handle = tester.ensureSemantics();
    expect(split(), 50);
    await _tabTo(tester, find.byType(LookCompare));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(split(), 45);
    handle.dispose();

    await tapWhenReady(
      tester,
      find.byKey(const ValueKey(LookCompareMode.single)),
    );
    final single = find.byKey(const Key('look-compare-single'));
    await pumpUntilFound(tester, single);
    expect(find.text('APPROXIMATE'), findsOneWidget);
    await _tabTo(tester, find.byType(LookCompare));
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(find.text('BEFORE'), findsOneWidget);
    await app.dispose();
  }, variant: onMac);

  for (final language in ['de', 'el', 'ru']) {
    testWidgets('the page, its question and the editor fit the smallest window '
        'in $language', (tester) async {
      final app = await _open(
        tester,
        size: const Size(960, 640),
        language: language,
      );
      await _slotsRead(tester, app);
      unawaited(app.models.connection.disconnect());
      await pumpUntilFound(tester, find.byKey(_connect));
      await _click(tester, 'looks-connect');
      await _slotsRead(tester, app);
      await tester.runAsync(
        () => app.models.looks.update(
          _plain(app).copyWith(name: 'A look with quite a long name indeed'),
        ),
      );
      // An overflow fails the test.
      await _openPlain(tester, app);
      for (var i = 0; i < 13; i++) {
        await _click(tester, 'look-base-next');
        await pumpRounds(tester, 2);
      }
      await _click(tester, 'look-editor-back');
      await pumpUntilFound(tester, find.byKey(const Key('look-leave')));
      await pumpRounds(tester, 5);
      await _click(tester, 'look-leave-discard');
      await pumpUntilFound(tester, find.byType(DesktopLooksPage));
      await app.dispose();
    }, variant: onMac);
  }
}
