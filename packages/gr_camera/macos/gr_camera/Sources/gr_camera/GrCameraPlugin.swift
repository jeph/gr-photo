import FlutterMacOS

/// Registers the camera layer's native code: the camera Wi-Fi join
/// ([WifiPlugin], `io.jeph.grphoto/wifi`). All of it shares one [NativeLog],
/// which the Wi-Fi channel switches and carries to Dart.
public final class GrCameraPlugin: NSObject, FlutterPlugin {
  public static func register(with registrar: FlutterPluginRegistrar) {
    let wifi = FlutterMethodChannel(
      name: "io.jeph.grphoto/wifi", binaryMessenger: registrar.messenger)
    let log = NativeLog(channel: wifi)
    _ = WifiPlugin(channel: wifi, log: log)
  }
}
