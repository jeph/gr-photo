import FlutterMacOS

/// `io.jeph.grphoto/wifi`: switches the native log (`setLogging`). The join
/// is no native code on a Mac: `MacWifiControl` in Dart runs macOS's
/// `networksetup`, with what [HostNetwork] tells it.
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
