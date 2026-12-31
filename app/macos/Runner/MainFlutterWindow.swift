import Cocoa
import FlutterMacOS

final class MainFlutterWindow: NSWindow {
  /// The height of a page's toolbar (`WindowDragArea.titleBarHeight`), in
  /// which the window buttons are centred.
  private static let titleBarHeight: CGFloat = 52
  private static let buttonsLeft: CGFloat = 13

  private var windowPlugin: WindowPlugin?
  private var updatesPlugin: UpdatesPlugin?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    contentViewController = flutterViewController
    title = AppDelegate.appName
    // The app draws the title bar. It says itself where the window can be
    // dragged by, as the system would take that from the buttons there.
    styleMask.insert(.fullSizeContentView)
    titlebarAppearsTransparent = true
    titleVisibility = .hidden
    isMovable = false
    contentMinSize = NSSize(width: 960, height: 640)
    let screen = screen?.visibleFrame.size ?? frame.size
    setContentSize(
      NSSize(width: min(1280, screen.width - 40), height: min(800, screen.height - 80)))
    center()
    setFrameAutosaveName("GR Photo")
    let center = NotificationCenter.default
    for name in [NSWindow.didResizeNotification, NSWindow.didExitFullScreenNotification] {
      center.addObserver(self, selector: #selector(placeWindowButtons), name: name, object: self)
    }
    placeWindowButtons()

    RegisterGeneratedPlugins(registry: flutterViewController)
    MediaPlugin.register(with: flutterViewController.registrar(forPlugin: "GrPhotoMediaPlugin"))
    let device = flutterViewController.registrar(forPlugin: "GrPhotoDevicePlugin")
    // `name`: the name the camera shows under Paired Devices. As on iOS it
    // is generic; the computer's own name often holds its owner's.
    // `version`: the version name `flutter build --build-name` sets, which
    // Settings shows.
    FlutterMethodChannel(name: "io.jeph.grphoto/device", binaryMessenger: device.messenger)
      .setMethodCallHandler { call, result in
        switch call.method {
        case "name":
          result("Mac")
        case "version":
          result(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString"))
        default:
          result(FlutterMethodNotImplemented)
        }
      }

    windowPlugin = WindowPlugin(
      messenger: flutterViewController.engine.binaryMessenger, window: self)
    updatesPlugin = UpdatesPlugin(messenger: flutterViewController.engine.binaryMessenger)

    super.awakeFromNib()
  }

  /// Whether the user closed it, which leaves the app running.
  private(set) var isClosed = false {
    didSet {
      if isClosed != oldValue { windowPlugin?.tellClosed(isClosed) }
    }
  }

  /// The close button. The app is asked, while there is a window to ask the
  /// user in, and closes it itself or not (`DesktopNavigation.askBeforeLeaving`).
  @objc func windowShouldClose(_ sender: NSWindow) -> Bool {
    guard (NSApp.delegate as? AppDelegate)?.guardsLeaving == true else { return true }
    windowPlugin?.requestClose()
    return false
  }

  override func close() {
    super.close()
    isClosed = true
  }

  /// In front of other apps' windows, and back when it is minimised or closed.
  func show() {
    NSApp.activate(ignoringOtherApps: true)
    deminiaturize(nil)
    makeKeyAndOrderFront(nil)
    isClosed = false
  }

  /// Centres the close, minimise and zoom buttons in the app's title bar,
  /// which is higher than the system's. AppKit moves them back whenever it
  /// lays the window out. In full screen they are in the system's own bar.
  @objc private func placeWindowButtons() {
    guard !styleMask.contains(.fullScreen),
      let close = standardWindowButton(.closeButton),
      let minimize = standardWindowButton(.miniaturizeButton),
      let zoom = standardWindowButton(.zoomButton),
      let titleBar = close.superview?.superview
    else { return }
    titleBar.frame = NSRect(
      x: 0, y: frame.height - Self.titleBarHeight,
      width: frame.width, height: Self.titleBarHeight)
    let step = minimize.frame.minX - close.frame.minX
    for (index, button) in [close, minimize, zoom].enumerated() {
      button.setFrameOrigin(
        NSPoint(
          x: Self.buttonsLeft + CGFloat(index) * step,
          y: (Self.titleBarHeight - button.frame.height) / 2))
    }
  }
}
