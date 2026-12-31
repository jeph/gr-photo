import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gr_fake_camera/gr_fake_camera.dart';
import 'package:gr_protocol/gr_protocol.dart'
    show WifiNetworkControl, WifiSecurity;
import 'package:grphoto/src/connection/domain/camera_tab.dart';
import 'package:grphoto/src/connection/domain/connection_status.dart';
import 'package:grphoto/src/shared/window/desktop_window.dart';

import '../support/test_app.dart';

/// A computer whose Wi-Fi is not left before [freed].
final class _StuckWifi implements WifiNetworkControl {
  new(this._camera);

  final WifiNetworkControl _camera;
  final freed = Completer<void>();

  @override
  Future<void> join({
    required String ssid,
    required String passphrase,
    required WifiSecurity security,
    required Duration timeout,
    bool approved = false,
  }) => _camera.join(
    ssid: ssid,
    passphrase: passphrase,
    security: security,
    timeout: timeout,
  );

  @override
  Future<void> leave() => freed.future;

  @override
  Future<String?> currentSsid() async => null;

  @override
  Stream<void> get lost => _camera.lost;
}

void main() {
  /// The app in a Mac's window, on the fake camera's Wi-Fi.
  Future<TestApp> onWifi(
    WidgetTester tester, {
    WifiNetworkControl Function(WifiNetworkControl camera)? wifi,
    int? downloadBytesPerSecond,
  }) async {
    final app = (await tester.runAsync(
      () => createTestApp(
        config: FakeCameraConfig(
          bonded: true,
          downloadBytesPerSecond: downloadBytesPerSecond,
        ),
        saveCamera: true,
        wifi: wifi,
      ),
    ))!;
    await app.pumpDesktop(tester);
    final connection = app.models.connection;
    unawaited(connection.openCamera(CameraTab.library, byUser: true));
    await pumpUntil(
      tester,
      () => connection.status == ConnectionStatus.connected,
      reason: 'Wi-Fi joined',
    );
    return app;
  }

  testWidgets("quitting turns the camera's Wi-Fi off first", (tester) async {
    final app = await onWifi(tester);
    expect(await quitWhenReady(tester), AppExitResponse.exit);
    expect(app.camera.wlanOn, isFalse);
    expect(app.camera.linkCount, 0);
    await app.dispose();
  }, variant: onMac);

  testWidgets('the camera is disconnected only once the user agreed to '
      'quit', (tester) async {
    final app = await onWifi(tester);
    final answers = <Completer<bool>>[];
    app.models.desktopNavigation.askBeforeLeaving(() {
      answers.add(Completer());
      return answers.last.future;
    });
    AppExitResponse? answer;
    for (final quit in [false, true]) {
      answer = null;
      unawaited(
        tester.binding.handleRequestAppExit().then((given) => answer = given),
      );
      await pumpRounds(tester, 10);
      expect(answer, isNull);
      expect(app.camera.wlanOn, isTrue);
      expect(app.models.connection.status, ConnectionStatus.connected);
      answers.last.complete(quit);
      await pumpUntil(tester, () => answer != null, reason: 'the answer');
      expect(answer, quit ? AppExitResponse.exit : AppExitResponse.cancel);
      expect(app.camera.wlanOn, !quit);
    }
    await app.dispose();
  }, variant: onMac);

  testWidgets('quitting does not wait for ever for a disconnect that '
      'hangs', (tester) async {
    late final _StuckWifi wifi;
    final app = await onWifi(
      tester,
      wifi: (camera) => wifi = _StuckWifi(camera),
    );
    AppExitResponse? answer;
    unawaited(
      tester.binding.handleRequestAppExit().then((given) => answer = given),
    );
    await tester.pump(const Duration(seconds: 5));
    expect(answer, isNull);
    await tester.pump(const Duration(seconds: 2));
    expect(answer, AppExitResponse.exit);

    wifi.freed.complete();
    await app.dispose();
  }, variant: onMac);

  testWidgets('quitting during a download asks first, once; staying goes on '
      'with it, and the Wi-Fi with it', (tester) async {
    final app = await onWifi(tester, downloadBytesPerSecond: 40000);
    final downloads = app.models.downloads;
    final model = app.models.library.model;
    await pumpUntil(tester, () => model.shots != null, reason: 'listing');
    unawaited(downloads.enqueue(model.serial!, model.shots!.take(2)));
    await pumpUntil(
      tester,
      () => downloads.current != null,
      reason: 'a download',
    );
    AppExitResponse? answer;
    Future<void> quit(String button) async {
      answer = null;
      unawaited(
        tester.binding.handleRequestAppExit().then((given) => answer = given),
      );
      await pumpRounds(tester, 5);
      expect(answer, isNull);
      await tapWhenReady(tester, find.byKey(Key(button)));
      await pumpUntil(tester, () => answer != null, reason: 'the answer');
    }

    await quit('download-quit-stay');
    expect(answer, AppExitResponse.cancel);
    expect(app.camera.wlanOn, isTrue);
    expect(downloads.current, isNotNull);

    await quit('download-quit-confirm');
    expect(answer, AppExitResponse.exit);
    expect(app.camera.wlanOn, isFalse);
    // For the next run.
    expect(downloads.remaining, 2);
    await app.dispose();
  }, variant: onMac);

  Future<void> closed(WidgetTester tester, TestApp app) => pumpUntil(
    tester,
    () => app.desktopWindow!.closed.value && app.camera.linkCount == 0,
    reason: 'the window closed and the camera let go',
  );

  testWidgets('closing the window lets go of the camera and leaves the app '
      'running; opened again it connects by itself', (tester) async {
    final app = await onWifi(tester);
    final window = app.desktopWindow!;
    window.closeRequests.add();
    await closed(tester, app);
    expect(window.actions, isNot(contains(WindowAction.quit)));
    expect(app.camera.wlanOn, isFalse);
    // The camera is nearby all the while.
    await tester.pump(const Duration(seconds: 30));
    expect(app.models.connection.status, ConnectionStatus.offline);
    expect(app.camera.linkCount, 0);

    window.closed.value = false;
    await pumpUntil(
      tester,
      () => app.camera.linkCount > 0,
      reason: 'the camera linked again',
    );
    expect(app.camera.wlanOn, isFalse);

    // Closed again before the link is complete.
    window.closeRequests.add();
    await closed(tester, app);
    await tester.pump(const Duration(seconds: 30));
    expect(app.camera.linkCount, 0);

    window.closed.value = false;
    await pumpUntil(
      tester,
      () => app.models.connection.status == ConnectionStatus.bluetooth,
      reason: 'the camera connected again',
    );
    // Quitting waits for what closing began.
    window.closeRequests.add();
    await tester.pump();
    expect(await quitWhenReady(tester), AppExitResponse.exit);
    expect(app.camera.linkCount, 0);
    await app.dispose();
  }, variant: onMac);

  testWidgets('a window closed and opened again connects by itself only when '
      'the user has the app do that', (tester) async {
    final app = await onWifi(tester);
    app.models.settings.connectWhenNearby = false;
    app.desktopWindow!.closeRequests.add();
    await closed(tester, app);
    app.desktopWindow!.closed.value = false;
    await tester.pump(const Duration(seconds: 30));
    expect(app.camera.linkCount, 0);
    await app.dispose();
  }, variant: onMac);

  testWidgets('the window stays open, and the camera connected, when the user '
      'is asked and stays', (tester) async {
    final app = await onWifi(tester);
    final answers = <Completer<bool>>[];
    app.models.desktopNavigation.askBeforeLeaving(() {
      answers.add(Completer());
      return answers.last.future;
    });
    final window = app.desktopWindow!;
    window.closeRequests.add();
    // Clicked again, and quit, before the answer.
    window.closeRequests.add();
    expect(await quitWhenReady(tester), AppExitResponse.cancel);
    expect(answers, hasLength(1));
    answers.single.complete(false);
    await pumpRounds(tester, 10);
    expect(window.closed.value, isFalse);
    expect(app.models.connection.status, ConnectionStatus.connected);

    window.closeRequests.add();
    await pumpRounds(tester, 2);
    answers.last.complete(true);
    await closed(tester, app);
    await app.dispose();
  }, variant: onMac);

  testWidgets('closing the window during a download asks first; the rest is '
      'kept for later', (tester) async {
    final app = await onWifi(tester, downloadBytesPerSecond: 40000);
    final downloads = app.models.downloads;
    final model = app.models.library.model;
    await pumpUntil(tester, () => model.shots != null, reason: 'listing');
    unawaited(downloads.enqueue(model.serial!, model.shots!.take(2)));
    await pumpUntil(
      tester,
      () => downloads.current != null,
      reason: 'a download',
    );
    final window = app.desktopWindow!;
    window.closeRequests.add();
    await pumpUntilFound(tester, find.text('Close while downloading?'));
    await tapWhenReady(tester, find.byKey(const Key('download-quit-stay')));
    await pumpRounds(tester, 5);
    expect(window.closed.value, isFalse);
    expect(downloads.current, isNotNull);

    window.closeRequests.add();
    await tapWhenReady(tester, find.byKey(const Key('download-quit-confirm')));
    await closed(tester, app);
    expect(downloads.remaining, 2);
    await app.dispose();
  }, variant: onMac);
}
