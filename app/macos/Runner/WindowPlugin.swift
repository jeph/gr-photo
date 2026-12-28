import Cocoa
import FlutterMacOS

/// `io.jeph.grphoto/desktop-window` (`PlatformDesktopWindow`): what the title
/// bar and menu bar that the app draws ask of the system, whether the window
/// fills the screen, and whether it is or should be closed.
final class WindowPlugin: NSObject {
  private let channel: FlutterMethodChannel
  private weak var window: MainFlutterWindow?

  init(messenger: FlutterBinaryMessenger, window: MainFlutterWindow) {
    channel = FlutterMethodChannel(
      name: "io.jeph.grphoto/desktop-window", binaryMessenger: messenger)
    self.window = window
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { return result(nil) }
      handle(call, result: result)
    }
    let center = NotificationCenter.default
    // Before the animation, so the page is laid out for what it ends in.
    center.addObserver(
      self, selector: #selector(enterFullScreen),
      name: NSWindow.willEnterFullScreenNotification, object: window)
    center.addObserver(
      self, selector: #selector(exitFullScreen),
      name: NSWindow.willExitFullScreenNotification, object: window)
  }

  @objc private func enterFullScreen() {
    channel.invokeMethod("fullScreen", arguments: true)
  }

  @objc private func exitFullScreen() {
    channel.invokeMethod("fullScreen", arguments: false)
  }

  func requestClose() {
    channel.invokeMethod("closeRequested", arguments: nil)
  }

  func tellClosed(_ closed: Bool) {
    channel.invokeMethod("closed", arguments: closed)
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "drag":
      drag()
    case "titleBarDoubleClick":
      titleBarDoubleClick()
    case "about":
      NSApp.orderFrontStandardAboutPanel(nil)
    case "hide":
      NSApp.hide(nil)
    case "hideOthers":
      NSApp.hideOtherApplications(nil)
    case "showAll":
      NSApp.unhideAllApplications(nil)
    case "quit":
      NSApp.terminate(nil)
    case "guardLeaving":
      (NSApp.delegate as? AppDelegate)?.guardsLeaving = true
    case "quitAnswered":
      (NSApp.delegate as? AppDelegate)?.quitPending = false
    case "show":
      window?.show()
    case "close":
      window?.close()
    case "requestClose":
      openWindow?.performClose(nil)
    case "toggleFullScreen":
      openWindow?.toggleFullScreen(nil)
    case "minimize":
      openWindow?.performMiniaturize(nil)
    case "zoom":
      openWindow?.performZoom(nil)
    case "bringAllToFront":
      NSApp.arrangeInFront(nil)
    default:
      return result(FlutterMethodNotImplemented)
    }
    result(nil)
  }

  /// Null while it is closed: the menu bar's commands for it are there still.
  private var openWindow: MainFlutterWindow? {
    guard let window, !window.isClosed else { return nil }
    return window
  }

  private func drag() {
    // The button may be up again by the time the app has asked.
    guard let event = NSApp.currentEvent, NSEvent.pressedMouseButtons & 1 != 0 else { return }
    window?.performDrag(with: event)
  }

  /// What System Settings › Desktop & Dock has a double click do.
  private func titleBarDoubleClick() {
    guard let window, !window.styleMask.contains(.fullScreen) else { return }
    switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
    case "Minimize":
      window.performMiniaturize(nil)
    case "None":
      break
    default:
      window.performZoom(nil)
    }
  }
}
