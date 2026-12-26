import 'package:gr_fake_camera/src/fake_camera.dart' show FakeGrCamera;
import 'package:gr_protocol/gr_protocol.dart';

/// A [FakeGrCamera] running in another process.
final class RemoteFakeCamera {
  new _();

  /// Opens the link to [link] (`ws://host:port`); throws when there is no
  /// camera program.
  static Future<RemoteFakeCamera> connect(Uri link) async =>
      throw UnimplementedError();

  /// The phone's Bluetooth, which sees the remote camera.
  BleTransport get transport => throw UnimplementedError();

  /// Joins the remote camera's access point.
  WifiNetworkControl get wifi => throw UnimplementedError();

  /// A client for the remote camera's HTTP API, whatever [host] the caller
  /// meant.
  GrHttpClient httpClient(String host, TraceSink? trace) =>
      throw UnimplementedError();

  /// Closes the link.
  Future<void> close() async => throw UnimplementedError();
}
