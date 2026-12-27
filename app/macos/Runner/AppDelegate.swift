import Cocoa
import FlutterMacOS

@main
final class AppDelegate: FlutterAppDelegate {
  /// "GR Photo", or "GR Photo Dev" for the `dev` flavor.
  static let appName =
    Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "GR Photo"

  override func applicationWillFinishLaunching(_ notification: Notification) {
    // The app's View menu has the item, in the app's language. AppKit would
    // add one of its own.
    UserDefaults.standard.register(defaults: ["NSFullScreenMenuItemEverywhere": false])
    super.applicationWillFinishLaunching(notification)
  }

  override func applicationDidFinishLaunching(_ notification: Notification) {
    // MainMenu.xib serves both flavors, so it can't hold the app's name.
    for item in NSApp.mainMenu?.items.first?.submenu?.items ?? [] {
      item.title = item.title.replacingOccurrences(of: "APP_NAME", with: Self.appName)
    }
    super.applicationDidFinishLaunching(notification)
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    true
  }
}
