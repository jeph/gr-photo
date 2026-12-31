import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:gr_fake_camera/gr_fake_camera.dart';
import 'package:grphoto/src/connection/presentation/connect_failure_view.dart';
import 'package:grphoto/src/connection/presentation/desktop_not_connected.dart';
import 'package:grphoto/src/library/presentation/desktop_whole_photo.dart';
import 'package:grphoto/src/settings/domain/settings.dart';
import 'package:grphoto/src/shared/widgets/desktop_pressable.dart';
import 'package:grphoto/src/shoot/domain/shoot_drive.dart';
import 'package:grphoto/src/shoot/domain/shoot_model.dart';
import 'package:grphoto/src/shoot/presentation/desktop_shoot_page.dart';
import 'package:grphoto/src/shoot/presentation/live_picture.dart';
import 'package:grphoto/src/shoot/presentation/shoot_widgets.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/test_app.dart';

/// The Mac's window with the fake GR IV paired and Shoot shown in [mode].
Future<TestApp> _openShoot(
  WidgetTester tester, {
  ShootMode mode = ShootMode.remote,
  FakeCameraConfig config = const FakeCameraConfig(bonded: true),
  void Function(TestApp app)? before,
}) async {
  final app = (await tester.runAsync(
    () => createTestApp(
      config: config,
      saveCamera: true,
      // Liveness probes would run every 5 s against a camera answering in
      // real time; a camera out of reach is given up in seconds.
      sessionOptions: const GrSessionOptions(
        livenessInterval: Duration(hours: 1),
        livenessLossAfter: Duration(hours: 2),
        scanTimeout: Duration(seconds: 2),
        bleReconnectDelays: [Duration(milliseconds: 50)],
        bleLostAfter: Duration(seconds: 2),
        maxBleReconnectAttempts: 2,
      ),
    ),
  ))!;
  app.models.settings.shootMode = mode;
  before?.call(app);
  await app.pumpDesktop(tester);
  await tapWhenReady(tester, find.byKey(const Key('sidebar-shoot')));
  await pumpUntilFound(tester, _page);
  if (mode == ShootMode.liveView) await tapWhenReady(tester, _connect);
  return app;
}

final Finder _page = find.byType(DesktopShootPage).hitTestable();
final Finder _connect = find.byKey(const Key('page-connect')).hitTestable();
final Finder _shutter = find.byKey(const Key('shoot-shutter'));
final Finder _picture = find.byKey(const Key('live-picture'));

Finder _stepper(String key) => find.byKey(Key('shoot-stepper-$key'));

Finder _in(Finder widget, String text) =>
    find.descendant(of: widget, matching: find.text(text));

/// Where [finder]'s box shows, which may be turned round.
Rect _onScreen(WidgetTester tester, Finder finder) {
  final box = tester.renderObject<RenderBox>(finder);
  return MatrixUtils.transformRect(
    box.getTransformTo(null),
    Offset.zero & box.size,
  );
}

ShootModel _model(WidgetTester tester) =>
    tester.widget<ShutterButton>(find.byType(ShutterButton)).model;

Future<void> _untilReady(WidgetTester tester) => pumpUntil(
  tester,
  () =>
      _shutter.evaluate().isNotEmpty &&
      tester.widget<DesktopPressable>(_shutter).onPressed != null,
  reason: 'shutter enabled',
);

Future<void> _untilStreaming(WidgetTester tester) async {
  await pumpUntilFound(tester, _picture);
  await _untilReady(tester);
  await pumpUntilFound(tester, _in(_stepper('av'), 'f/3.2'));
}

/// Waits until the camera holds [count] pictures.
Future<void> _untilTaken(WidgetTester tester, TestApp app, int count) =>
    pumpUntil(
      tester,
      () => app.camera.photos.length == count,
      reason: '$count pictures on the camera',
    );

/// Moves the focus with Tab until [control] has it.
Future<void> _tabTo(WidgetTester tester, Finder control) async {
  bool focused() {
    final focus = FocusManager.instance.primaryFocus?.context;
    if (focus == null) return false;
    final wanted = control.evaluate().single;
    var found = focus == wanted;
    focus.visitAncestorElements((e) => !(found = found || e == wanted));
    return found;
  }

  for (var i = 0; i < 40 && !focused(); i++) {
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
  }
  expect(focused(), isTrue, reason: 'Tab reaches $control');
}

void main() {
  group('Remote', () {
    testWidgets('a camera that is off is turned on, and Space takes one '
        'picture however long it is held', (tester) async {
      final app = await _openShoot(
        tester,
        config: const FakeCameraConfig(bonded: true, poweredOn: false),
      );
      await _untilReady(tester);
      expect(app.camera.poweredOn, isTrue);
      expect(app.camera.wlanOn, isFalse, reason: 'Bluetooth is enough');
      expect(find.text('Click or press Space to shoot'), findsOneWidget);
      await pumpUntilFound(tester, find.text('1,234'));
      expect(find.text('500'), findsOneWidget);
      expect(find.text('82%'), findsOneWidget);
      await pumpUntilFound(
        tester,
        _in(find.byKey(const Key('shoot-exposure')), 'Av'),
      );

      final before = app.camera.photos.length;
      await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
      await _untilTaken(tester, app, before + 1);
      expect(
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.space),
        isTrue,
        reason: 'the Mac beeps at a key nothing takes',
      );
      await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
      await pumpRounds(tester, 20);
      expect(app.camera.photos, hasLength(before + 1));

      await tester.tap(_shutter);
      await _untilTaken(tester, app, before + 2);
      await app.dispose();
    }, variant: onMac);

    testWidgets('Space presses the control Tab went to, until a click on the '
        'page makes it the shutter again', (tester) async {
      final app = await _openShoot(tester);
      await _untilReady(tester);
      final before = app.camera.photos.length;
      final tenSeconds = find.byKey(const ValueKey(ShootTimer.tenSeconds));
      await _tabTo(tester, tenSeconds);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await pumpUntil(
        tester,
        () => _model(tester).driveAndTimer?.$2 == ShootTimer.tenSeconds,
        reason: 'the self-timer of the focused segment',
      );
      await tester.tap(find.byKey(const ValueKey(ShootTimer.off)));
      await pumpUntil(
        tester,
        () => _model(tester).driveAndTimer?.$2 == ShootTimer.off,
        reason: 'the self-timer off',
      );
      expect(app.camera.photos, hasLength(before));

      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await _untilTaken(tester, app, before + 1);
      await app.dispose();
    }, variant: onMac);

    testWidgets('Space held on the focused shutter starts the self-timer and '
        'does not cancel it again', (tester) async {
      final app = await _openShoot(tester);
      await _untilReady(tester);
      await tester.tap(find.byKey(const ValueKey(ShootTimer.tenSeconds)));
      await pumpUntil(
        tester,
        () => _model(tester).driveAndTimer?.$2 == ShootTimer.tenSeconds,
        reason: 'the self-timer on',
      );
      await _tabTo(tester, _shutter);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
      await pumpUntilFound(tester, find.byKey(const Key('shoot-countdown')));
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.space);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
      await pumpRounds(tester, 5);
      expect(find.byKey(const Key('shoot-countdown')), findsOneWidget);
      expect(
        find.text('Click or press Space to cancel the self-timer'),
        findsOneWidget,
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await pumpUntil(
        tester,
        () => find.byKey(const Key('shoot-countdown')).evaluate().isEmpty,
        reason: 'countdown cancelled',
      );
      await app.dispose();
    }, variant: onMac);

    testWidgets('the drive is chosen from its menu', (tester) async {
      final app = await _openShoot(tester);
      await _untilReady(tester);
      await tester.tap(find.byKey(const Key('shoot-drive')));
      await tapWhenReady(tester, find.text('Continuous'));
      await pumpUntilFound(
        tester,
        _in(find.byKey(const Key('shoot-drive')), 'Continuous'),
      );
      await app.dispose();
    }, variant: onMac);

    testWidgets('a picture the camera refuses is told in a toast', (
      tester,
    ) async {
      final app = await _openShoot(
        tester,
        config: const FakeCameraConfig(bonded: true, remainingPictures: 0),
      );
      await _untilReady(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await pumpUntilFound(
        tester,
        find.textContaining("The camera didn't take the picture"),
      );
      await app.dispose();
    }, variant: onMac);

    testWidgets('a camera switched off offers to turn it on; on another page '
        'Space takes no picture', (tester) async {
      final app = await _openShoot(tester);
      await _untilReady(tester);
      app.camera.poweredOn = false;
      await tapWhenReady(tester, find.byKey(const Key('shoot-turn-on')));
      await _untilReady(tester);
      expect(app.camera.poweredOn, isTrue);

      final before = app.camera.photos.length;
      await tapWhenReady(tester, find.byKey(const Key('sidebar-library')));
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await pumpRounds(tester, 30);
      expect(app.camera.photos, hasLength(before));
      await app.dispose();
    }, variant: onMac);

    testWidgets('a camera out of reach is not connected, with the way to '
        'connect', (tester) async {
      final app = await _openShoot(tester);
      await _untilReady(tester);
      app.camera.inRange = false;
      await pumpUntilFound(tester, find.byType(DesktopNotConnected));
      expect(_shutter, findsNothing);
      // The mode is still the user's to choose.
      await tester.tap(find.byKey(const ValueKey(ShootMode.liveView)));
      await tester.pump();
      expect(app.models.settings.shootMode, ShootMode.liveView);
      await app.dispose();
    }, variant: onMac);
  });

  group('live view', () {
    testWidgets('the whole picture lies free of the controls beside it, at '
        'every window size and however the camera is held', (tester) async {
      final app = await _openShoot(tester, mode: ShootMode.liveView);
      await _untilStreaming(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await pumpUntilFound(tester, find.text('Taken since live view opened'));
      for (final held in [
        GrCameraOrientation.positive,
        GrCameraOrientation.values.last,
      ]) {
        app.camera.orientation = held;
        for (final size in const [
          Size(1280, 800),
          Size(1600, 980),
          Size(960, 640),
        ]) {
          setWindowSize(tester, size);
          await pumpRounds(tester, 5);
          expect(tester.takeException(), isNull, reason: '$held in $size');
          final picture = _onScreen(tester, _picture);
          final page = tester.getRect(find.byType(LivePicture)).inflate(.5);
          expect(page.contains(picture.topLeft), isTrue);
          expect(picture.bottom <= page.bottom, isTrue);
          for (final control in [
            _shutter,
            _stepper('av'),
            find.text('Taken since live view opened'),
            find.byKey(const ValueKey(ShootMode.remote)),
          ]) {
            expect(
              tester.getRect(control).overlaps(picture),
              isFalse,
              reason: '$control in $size',
            );
          }
        }
      }
      await app.dispose();
    }, variant: onMac);

    testWidgets('a setting is stepped by its arrows, by a value next to it, '
        'by the arrow keys and from the menu; one the mode leaves to the '
        'camera only shows', (tester) async {
      final app = await _openShoot(tester, mode: ShootMode.liveView);
      await _untilStreaming(tester);
      final av = _stepper('av');
      String? aperture() =>
          _model(tester).liveView.props?.setting('av')?.current;
      Future<void> untilAperture(String value) async {
        await pumpUntil(tester, () => aperture() == value, reason: 'f/$value');
        await tester.pump();
      }

      expect(find.text('Shutter, set by the camera'), findsOneWidget);
      expect(
        find.descendant(
          of: _stepper('tv'),
          matching: find.byIcon(Icons.chevron_right_rounded),
        ),
        findsNothing,
      );

      await tester.tap(
        find.descendant(
          of: av,
          matching: find.byIcon(Icons.chevron_right_rounded),
        ),
      );
      await untilAperture('3.2');
      // The first value has nothing below it, and its arrow opens no menu.
      await tester.tap(_in(av, 'f/2.8').last);
      await untilAperture('2.8');
      await tester.tap(
        find.descendant(
          of: av,
          matching: find.byIcon(Icons.chevron_left_rounded),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('f/16'), findsNothing);

      await _tabTo(tester, av);
      final before = app.camera.photos.length;
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await untilAperture('3.2');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await untilAperture('3.5');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await untilAperture('3.2');

      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tapWhenReady(tester, find.text('f/16'));
      await untilAperture('16');
      expect(app.camera.photos, hasLength(before));

      // The focused stepper goes away: Space is the shutter's then, not the
      // sidebar's, where the focus was before.
      await _tabTo(tester, av);
      app.camera.setExposureMode(BleExposureMode.tv);
      await pumpUntilFound(tester, find.text('Aperture, set by the camera'));
      await _untilReady(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await _untilTaken(tester, app, before + 1);
      expect(_page, findsOneWidget);
      await app.dispose();
    }, variant: onMac);

    testWidgets('metering is chosen from its row '
        'in the side panel', (tester) async {
      final app = await _openShoot(tester, mode: ShootMode.liveView);
      await _untilStreaming(tester);
      final metering = find.byKey(const Key('shoot-option-meteringMode'));
      await tapWhenReady(tester, metering);
      await tapWhenReady(tester, find.text('Spot'));
      await pumpUntilFound(tester, _in(metering, 'Spot'));
      await app.dispose();
    }, variant: onMac);

    testWidgets('a screen reader steps a setting', (tester) async {
      final semantics = tester.ensureSemantics();
      final app = await _openShoot(tester, mode: ShootMode.liveView);
      await _untilStreaming(tester);
      final iso = find.semantics.byPredicate(
        (node) =>
            node.getSemanticsData().label == 'ISO' && !node.isMergedIntoParent,
      );
      expect(
        iso,
        isSemantics(
          label: 'ISO',
          value: '200',
          increasedValue: '250',
          decreasedValue: '160',
          isButton: true,
          hasIncreaseAction: true,
          hasDecreaseAction: true,
          hasTapAction: true,
        ),
      );
      tester.semantics.increase(iso);
      await pumpUntil(
        tester,
        () => _model(tester).liveView.props?.setting('sv')?.current == '250',
        reason: 'ISO 250',
      );
      await app.dispose();
      semantics.dispose();
    }, variant: onMac);

    testWidgets('a click in the picture focuses there and gives Space back to '
        'the shutter; each shot taken opens in the viewer', (tester) async {
      final app = await _openShoot(tester, mode: ShootMode.liveView);
      await _untilStreaming(tester);
      await _tabTo(tester, _stepper('av'));
      final picture = tester.getRect(_picture);
      await tester.tapAt(
        picture.topLeft + picture.size.center(Offset.zero) / 2,
      );
      await pumpUntil(
        tester,
        () => app.camera.focusPoints.isNotEmpty,
        reason: 'the focus point',
      );

      for (var i = 1; i <= 2; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await pumpUntil(
          tester,
          () => _model(tester).liveView.taken.length == i,
          reason: '$i taken',
        );
        await _untilReady(tester);
      }
      final taken = _model(tester).liveView.taken;
      await tapWhenReady(tester, find.byKey(ValueKey(taken.last.primary)));
      final viewer = find.byType(DesktopWholePhoto);
      await pumpUntilFound(tester, viewer);
      final selection = tester.widget<DesktopWholePhoto>(viewer).selection;
      expect(selection.shots.map((s) => s.key), taken.map((s) => s.key));
      expect(selection.current?.key, taken.last.key);
      expect(taken.first, isNot(taken.last));

      // The page shows no choice of shots, so there is none to make.
      await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
      expect(selection.isEmpty, isTrue);
      expect(find.byKey(const Key('photo-pick')), findsNothing);
      await tester.tap(find.byKey(const Key('library-download')));
      await pumpUntil(
        tester,
        () => app.media.shots.isNotEmpty,
        reason: 'the shot downloaded',
      );

      // The viewer lies over the page, and its Space closes it.
      await pumpRounds(tester, 20);
      final before = app.camera.photos.length;
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await pumpUntil(
        tester,
        () => viewer.evaluate().isEmpty,
        reason: 'the viewer closed',
      );
      expect(app.camera.photos, hasLength(before));

      // One deleted leaves the viewer.
      await tapWhenReady(tester, find.byKey(ValueKey(taken.last.primary)));
      await pumpUntilFound(tester, viewer);
      final reopened = tester.widget<DesktopWholePhoto>(viewer).selection;
      final library = app.models.library.model;
      await pumpUntil(
        tester,
        () =>
            {...?library.shots?.map((s) => s.key)}
                .containsAll(taken.map((s) => s.key)),
        reason: 'both shots listed, was ${library.shots?.length}',
      );
      expect(app.camera.removePhoto(taken.last.primary.path), isTrue);
      await pumpUntil(
        tester,
        () => reopened.shots.length == 1,
        reason: 'the deleted shot gone from the viewer',
      );
      expect(reopened.current?.key, taken.first.key);
      await app.dispose();
    }, variant: onMac);

    testWidgets('the page comes back in live view, which stops meanwhile', (
      tester,
    ) async {
      final app = await _openShoot(tester, mode: ShootMode.liveView);
      await _untilStreaming(tester);
      await tapWhenReady(tester, find.byKey(const Key('sidebar-library')));
      await pumpUntil(
        tester,
        () => app.camera.liveViewStreams == 0,
        reason: 'live view stopped',
      );
      await tapWhenReady(tester, find.byKey(const Key('sidebar-shoot')));
      await _untilStreaming(tester);
      final live = tester.widget<DesktopPressable>(
        find.descendant(
          of: find.byKey(const ValueKey(ShootMode.liveView)),
          matching: find.byType(DesktopPressable),
          matchRoot: true,
        ),
      );
      expect(live.selected, isTrue);
      await app.dispose();
    }, variant: onMac);

    testWidgets('while the Wi-Fi is joined the settings wait; a join that '
        'fails says why, and Remote still works', (tester) async {
      final app = await _openShoot(
        tester,
        mode: ShootMode.liveView,
        before: (app) => app.camera.dropWifi(recoverable: false),
      );
      await pumpUntilFound(
        tester,
        find.text("Live view comes over GR IV's Wi-Fi"),
      );
      expect(_in(_stepper('av'), '—'), findsOneWidget);
      expect(tester.widget<DesktopPressable>(_shutter).onPressed, isNull);
      await pumpUntilFound(tester, find.byType(ConnectFailureView));
      expect(find.byType(DesktopNotConnected), findsNothing);

      await tester.tap(find.byKey(const ValueKey(ShootMode.remote)));
      await _untilReady(tester);
      await app.dispose();
    }, variant: onMac);

    testWidgets('a join under way for the Library shows as one here too', (
      tester,
    ) async {
      final app = (await tester.runAsync(
        () => createTestApp(
          config: const FakeCameraConfig(
            bonded: true,
            joinDelay: Duration(seconds: 5),
          ),
          saveCamera: true,
        ),
      ))!;
      await app.pumpDesktop(tester);
      await tapWhenReady(tester, _connect);
      await pumpUntilFound(tester, find.text('Connected via Bluetooth'));
      await tester.tap(find.byKey(const Key('sidebar-shoot')));
      await pumpUntilFound(tester, _page);
      expect(
        find.descendant(of: _page, matching: find.text('Connecting to Wi-Fi…')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey(ShootMode.liveView)));
      await tester.pump();
      expect(
        find.text("Live view comes over GR IV's Wi-Fi").hitTestable(),
        findsOneWidget,
      );
      await _untilStreaming(tester);
      await app.dispose();
    }, variant: onMac);
  });
}
