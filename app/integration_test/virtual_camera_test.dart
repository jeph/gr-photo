import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:grphoto/main.dart' as app;
import 'package:grphoto/src/app/app_dirs.dart';
import 'package:grphoto/src/library/presentation/shot_cell.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

/// The whole app on an emulator or simulator against the virtual camera
/// program, whose control API plays the user at the camera: pairing, the
/// Library and downloads, then the camera's Wi-Fi dropping, a new shot, the
/// camera turned off and on, and the camera out of range and back.
///
/// Run with `tool/virtual_camera_test.sh <device>`, which starts the
/// program. Skipped without it, when all integration tests run.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'pair, download, and come back after each loss',
    (tester) async {
      const control = String.fromEnvironment('GR_VIRTUAL_CAMERA_CONTROL');
      final camera = _CameraControl(Uri.parse(control));
      addTearDown(camera.close);

      // Start from a first run: no saved camera, downloads or caches.
      final dirs = await appDirectories();
      for (final d in [dirs.data, dirs.cache]) {
        final folder = Directory('${d.path}/virtual-camera');
        if (folder.existsSync()) await folder.delete(recursive: true);
      }
      await app.main();

      // Pairing, with the camera's own steps done at the camera.
      await _tapWhenShown(tester, const Key('cameras-add'));
      await camera.act('pairing', {'do': 'open'});
      await _tapWhenShown(tester, const Key('pair-add-1234567'));
      await _tapWhenShown(tester, const Key('pair-start'));
      await _waitForCamera(tester, camera, 'pairing', 'pending');
      await camera.act('pairing', {'do': 'confirm'});
      await _tapWhenShown(tester, const Key('pairing-done-button'));

      // The Library joins the camera's Wi-Fi; Android asks the first time.
      await _tapWhenShown(tester, const Key('camera-card-library'));
      if (Platform.isAndroid) {
        await _tapWhenShown(tester, const Key('wifi-consent-join'));
      }
      await _waitForPill(tester, 'Wi-Fi');
      final cells = find.byType(ShotCell);
      await _pumpUntil(
        tester,
        () => cells.evaluate().isNotEmpty,
        reason: 'the shots in the Library',
      );

      // The newest shots are a JPEG and a DNG: each kind has its own action.
      for (final (index, kind) in [(0, 'jpeg'), (1, 'raw')]) {
        await tester.longPress(cells.at(index));
        await _tapWhenShown(tester, ValueKey('selection-download:$kind'));
        await _pumpUntil(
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
      await _pumpUntil(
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
      await _pumpUntil(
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
    skip: !const bool.hasEnvironment('GR_VIRTUAL_CAMERA_CONTROL'),
    timeout: const Timeout(Duration(minutes: 10)),
  );
}

/// The virtual camera program's control API.
final class _CameraControl {
  new(this._base);

  final Uri _base;
  final _http = HttpClient();

  Future<Map<String, Object?>> state() async =>
      await _answer(await _http.getUrl(_base.resolve('/state')));

  /// Fails the test when the camera refuses the action.
  Future<void> act(String name, [Map<String, Object?> body = const {}]) async {
    final request = await _http.postUrl(_base.resolve('/actions/$name'));
    request.headers.contentType = ContentType.json;
    request.write(jsonEncode(body));
    expect(await _answer(request), containsPair('accepted', true));
  }

  Future<Map<String, Object?>> _answer(HttpClientRequest request) async {
    final response = await request.close();
    final body = await utf8.decodeStream(response);
    expect(response.statusCode, HttpStatus.ok, reason: body);
    return jsonDecode(body) as Map<String, Object?>;
  }

  void close() => _http.close(force: true);
}

Future<void> _waitForCamera(
  WidgetTester tester,
  _CameraControl camera,
  String field,
  Object value,
) async {
  final end = DateTime.now().add(const Duration(seconds: 30));
  while ((await camera.state())[field] != value) {
    if (DateTime.now().isAfter(end)) fail('timed out: $field is not $value');
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _tapWhenShown(WidgetTester tester, Key key) async {
  // Each page slides in over the last; tap once a button can take it.
  final button = find.byKey(key).hitTestable();
  await _pumpUntil(
    tester,
    () => button.evaluate().isNotEmpty,
    reason: '$key to take a tap',
  );
  await tester.tap(button);
  await tester.pump();
}

/// Waits until the camera pill words the link as [words].
Future<void> _waitForPill(WidgetTester tester, String words) {
  final pill = find.byKey(const Key('camera-pill-state'));
  return _pumpUntil(
    tester,
    () => tester.widgetList<Text>(pill).any((text) => text.data == words),
    timeout: const Duration(seconds: 90),
    reason: 'the camera pill to say $words',
  );
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() done, {
  required String reason,
  Duration timeout = const Duration(seconds: 30),
}) async {
  final end = DateTime.now().add(timeout);
  while (!done()) {
    if (DateTime.now().isAfter(end)) fail('timed out waiting for $reason');
    await tester.pump(const Duration(milliseconds: 100));
  }
}
