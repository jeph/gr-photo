import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gr_fake_camera/gr_fake_camera.dart';
import 'package:gr_protocol/gr_protocol.dart'
    show WifiNetworkControl, WifiSecurity;
import 'package:grphoto/src/connection/domain/camera_tab.dart';
import 'package:grphoto/src/connection/domain/connection_status.dart';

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
    unawaited(connection.openCamera(CameraTab.library));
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
}
