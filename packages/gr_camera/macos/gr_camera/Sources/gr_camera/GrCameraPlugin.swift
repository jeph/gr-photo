import FlutterMacOS

/// Registers the camera layer's native code: the native log's switch
/// ([WifiPlugin], `io.jeph.grphoto/wifi`), the Mac's network connections
/// ([HostNetwork], `io.jeph.grphoto/host-network`) and the Bluetooth setting
/// pairing needs ([PairingSettingPlugin], `io.jeph.grphoto/pairing-setting`).
/// All of it shares one [NativeLog], which the Wi-Fi channel switches and
/// carries to Dart.
public final class GrCameraPlugin: NSObject, FlutterPlugin {
  public static func register(with registrar: FlutterPluginRegistrar) {
    let wifi = FlutterMethodChannel(
      name: "io.jeph.grphoto/wifi", binaryMessenger: registrar.messenger)
    let log = NativeLog(channel: wifi)
    _ = WifiPlugin(channel: wifi, log: log)
    _ = HostNetwork(
      channel: FlutterMethodChannel(
        name: "io.jeph.grphoto/host-network", binaryMessenger: registrar.messenger),
      log: log)
    _ = PairingSettingPlugin(
      channel: FlutterMethodChannel(
        name: "io.jeph.grphoto/pairing-setting", binaryMessenger: registrar.messenger),
      log: log)
  }
}
