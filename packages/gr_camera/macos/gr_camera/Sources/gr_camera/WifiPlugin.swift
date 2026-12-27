import FlutterMacOS

/// `io.jeph.grphoto/wifi`: switches the native log (`setLogging`). Every
/// other method is answered as not implemented, `join`, `leave` and
/// `currentSsid` included, which `PlatformWifiControl` reports as
/// `unsupported`.
final class WifiPlugin {
  private let log: NativeLog

  /// Answers [channel] for as long as the channel's engine runs.
  init(channel: FlutterMethodChannel, log: NativeLog) {
    self.log = log
    channel.setMethodCallHandler { call, result in self.handle(call, result: result) }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "setLogging":
      log.isEnabled = call.arguments as? Bool ?? false
      log("macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}
