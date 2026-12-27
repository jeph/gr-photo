import FlutterMacOS
import os

/// The log of the plugin's native code. A line goes to the unified log and
/// to Dart (`log` on the Wi-Fi channel, which records it in the debug log),
/// and only while the app's "Enable debug logging" is on. Main queue only.
final class NativeLog {
  private static let logger = Logger(subsystem: "io.jeph.grphoto", category: "camera")

  private let channel: FlutterMethodChannel

  /// The app's setting, sent through `setLogging` when the engine starts
  /// and whenever it changes.
  var isEnabled = false

  init(channel: FlutterMethodChannel) {
    self.channel = channel
  }

  func callAsFunction(_ message: String) {
    guard isEnabled else { return }
    Self.logger.info("\(message, privacy: .public)")
    channel.invokeMethod("log", arguments: message)
  }
}
