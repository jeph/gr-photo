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

  /// Whether the app answers each request to quit or to close its window
  /// (`WindowAction.guardLeaving`). Not while it starts, when nothing would end
  /// `quitPending`.
  var guardsLeaving = false

  /// The app was asked to quit and has not answered yet: it can be asking the
  /// user.
  var quitPending = false

  /// Flutter lets a second request through while it waits for the app's
  /// answer to the first.
  override func applicationShouldTerminate(_ sender: NSApplication)
    -> NSApplication.TerminateReply
  {
    if quitPending {
      (mainFlutterWindow as? MainFlutterWindow)?.show()
      return .terminateCancel
    }
    let reply = super.applicationShouldTerminate(sender)
    quitPending = guardsLeaving && reply == .terminateCancel
    return reply
  }

  /// Closed, the window leaves the app in the Dock.
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    false
  }

  /// A click in the Dock, or the app opened once more.
  override func applicationShouldHandleReopen(
    _ sender: NSApplication, hasVisibleWindows flag: Bool
  ) -> Bool {
    guard let window = mainFlutterWindow as? MainFlutterWindow, window.isClosed else { return true }
    window.show()
    return false
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    true
  }
}
