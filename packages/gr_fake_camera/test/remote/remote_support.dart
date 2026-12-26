import 'dart:io';

import 'package:gr_fake_camera/gr_fake_camera.dart';
import 'package:gr_protocol/gr_protocol.dart';

import '../support.dart';

/// A camera program's parts in this process, on free loopback ports.
final class VirtualCamera {
  new _(this.camera, this.link, this.port, this.log);

  static Future<VirtualCamera> start(
    FakeCameraConfig config, {
    int port = 0,
  }) async {
    final camera = await startCamera(config);
    final log = <String>[];
    final link = VirtualCameraServer(camera, log: log.add);
    return VirtualCamera._(camera, link, await link.start(port: port), log);
  }

  final FakeGrCamera camera;
  final VirtualCameraServer link;
  final int port;

  /// What the program logged.
  final List<String> log;

  Uri get address => Uri.parse('ws://127.0.0.1:$port');

  Future<void> close() async {
    await link.close();
    await camera.close();
  }
}

GrSession remoteSession(RemoteFakeCamera phone) => GrSession(
  transport: phone.transport,
  wifi: phone.wifi,
  options: fastSessionOptions,
  httpFactory: phone.httpClient,
);

/// Whether the camera's HTTP API answers at [port].
Future<bool> httpAnswers(int port) async {
  final client = HttpClient();
  try {
    final request = await client.get('127.0.0.1', port, '/v1/ping');
    final response = await request.close();
    await response.drain<void>();
    return response.statusCode == HttpStatus.ok;
  } on IOException {
    return false;
  } finally {
    client.close(force: true);
  }
}
