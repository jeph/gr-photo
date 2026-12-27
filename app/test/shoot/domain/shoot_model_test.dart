import 'package:flutter_test/flutter_test.dart';
import 'package:gr_fake_camera/gr_fake_camera.dart';
import 'package:grphoto/src/connection/domain/camera_tab.dart';
import 'package:grphoto/src/settings/domain/settings.dart';
import 'package:grphoto/src/shoot/domain/live_view_controller.dart';
import 'package:grphoto/src/shoot/domain/shoot_drive.dart';
import 'package:grphoto/src/shoot/domain/shoot_model.dart';

import '../../support/test_app.dart';

/// Shoot showing in [mode], with the shutter ready and live view streaming
/// where [mode] has it.
Future<(TestApp, ShootModel)> _inShoot(ShootMode mode) async {
  final app = await createTestApp(
    config: const FakeCameraConfig(bonded: true),
    saveCamera: true,
  );
  addTearDown(app.dispose);
  final models = app.models;
  models.settings.shootMode = mode;
  final shoot = ShootModel(
    connection: models.connection,
    settings: models.settings,
    idle: models.idle,
  );
  addTearDown(shoot.dispose);
  await models.connection.openCamera(CameraTab.shoot);
  shoot.visible = true;
  await _until(() => shoot.canShoot, 'the shutter');
  if (mode == ShootMode.liveView) {
    await _until(
      () => shoot.liveView.phase == LiveViewPhase.streaming,
      'the picture',
    );
  }
  return (app, shoot);
}

Future<void> _until(bool Function() condition, String what) async {
  final watch = Stopwatch()..start();
  while (!condition()) {
    if (watch.elapsed > const Duration(seconds: 20)) {
      fail('timed out waiting for $what');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  test('live view keeps the Wi-Fi in use while it streams: not under the '
      'viewer, on Remote or behind another tab', () async {
    final (app, shoot) = await _inShoot(ShootMode.liveView);
    final connection = app.models.connection;
    final live = shoot.liveView;
    expect(connection.wifiBusy, isTrue);

    live.covered = true;
    expect(connection.wifiBusy, isFalse);
    live.covered = false;
    await _until(() => connection.wifiBusy, 'the picture again');

    shoot.mode = ShootMode.remote;
    expect(connection.wifiBusy, isFalse);
    shoot.mode = ShootMode.liveView;
    await _until(() => connection.wifiBusy, 'the picture again');

    shoot.visible = false;
    expect(connection.wifiBusy, isFalse);
  });

  test('the pictures taken in live view are listed newest first, a RAW+JPEG '
      'pair as one, until live view is left', () async {
    final (app, shoot) = await _inShoot(ShootMode.liveView);
    final live = shoot.liveView;
    expect(live.taken, isEmpty);

    for (final file in ['R0009001.JPG', 'R0009002.JPG', 'R0009002.DNG']) {
      app.camera.addPhoto(
        FakePhoto('100RICOH', file, DateTime(2026, 11, 5, 8)),
      );
    }
    await _until(
      () => live.taken.expand((s) => s.files).length == 3,
      'the pictures',
    );
    expect(
      [for (final shot in live.taken) (shot.jpeg?.name, shot.raw?.name)],
      [('R0009002.JPG', 'R0009002.DNG'), ('R0009001.JPG', null)],
    );

    shoot.mode = ShootMode.remote;
    expect(live.taken, isEmpty);
  });

  test('a shutter key takes a picture while Shoot shows, and is not its key '
      'under the viewer or on another tab', () async {
    final (app, shoot) = await _inShoot(ShootMode.remote);
    final before = app.camera.photos.length;
    expect(shoot.shutterKeyPressed(), isTrue);
    await _until(() => app.camera.photos.length == before + 1, 'the picture');
    await _until(() => !shoot.capturing, 'the end of the capture');

    shoot.liveView.covered = true;
    expect(shoot.shutterKeyPressed(), isFalse);
    shoot.liveView.covered = false;
    shoot.visible = false;
    expect(shoot.shutterKeyPressed(), isFalse);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(app.camera.photos, hasLength(before + 1));
  });

  test('continuous drive has no self-timer to set', () async {
    final (_, shoot) = await _inShoot(ShootMode.remote);
    await _until(() => shoot.driveAndTimer != null, 'the drive');
    expect(shoot.canSetTimer, isTrue);

    await shoot.setDrive(ShootDrive.continuous);
    await _until(
      () => shoot.driveAndTimer?.$1 == ShootDrive.continuous,
      'continuous drive',
    );
    expect(shoot.canShoot, isTrue);
    expect(shoot.canSetTimer, isFalse);
  });

  test('only the settings the exposure mode leaves to the app are '
      'editable', () async {
    final (_, shoot) = await _inShoot(ShootMode.liveView);
    final live = shoot.liveView;
    // Av: the camera picks the shutter speed.
    expect(live.props?.setting('tv')?.current, isNotNull);
    expect(live.editableSetting('tv'), isNull);
    expect(live.editableSetting('av')?.options, contains('4.0'));
  });
}
