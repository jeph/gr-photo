import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:grphoto/src/app/app_dirs.dart';
import 'package:material_ui/material_ui.dart';

/// Whether `tool/virtual_camera_test.sh` runs the test, with the virtual
/// camera program started.
const bool hasVirtualCamera = bool.hasEnvironment('GR_VIRTUAL_CAMERA_CONTROL');

/// Starts from a first run: no saved camera, downloads or caches.
Future<void> deleteVirtualCameraData() async {
  final dirs = await appDirectories();
  for (final d in [dirs.data, dirs.cache]) {
    final folder = Directory('${d.path}/virtual-camera');
    if (folder.existsSync()) await folder.delete(recursive: true);
  }
}

/// The virtual camera program's control API.
final class VirtualCameraControl {
  /// The one [hasVirtualCamera] tells of.
  new()
    : _base = Uri.parse(
        const String.fromEnvironment('GR_VIRTUAL_CAMERA_CONTROL'),
      );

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

Future<void> waitForCamera(
  WidgetTester tester,
  VirtualCameraControl camera,
  String field,
  Object value,
) async {
  final end = DateTime.now().add(const Duration(seconds: 30));
  while ((await camera.state())[field] != value) {
    if (DateTime.now().isAfter(end)) fail('timed out: $field is not $value');
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> tapWhenShown(WidgetTester tester, Key key) async {
  // Each page slides in over the last; tap once a button can take it.
  final button = find.byKey(key).hitTestable();
  await pumpUntil(
    tester,
    () => button.evaluate().isNotEmpty,
    reason: '$key to take a tap',
  );
  await tester.tap(button);
  await tester.pump();
}

/// Waits until the text with [key] is what [words] looks for.
Future<void> waitForText(
  WidgetTester tester,
  Key key,
  Pattern words, {
  Duration timeout = const Duration(seconds: 90),
}) {
  final texts = find.byKey(key);
  return pumpUntil(
    tester,
    () => tester
        .widgetList<Text>(texts)
        .any((text) => words.matchAsPrefix(text.data ?? '') != null),
    timeout: timeout,
    reason: '$key to say $words',
  );
}

Future<void> pumpUntil(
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
