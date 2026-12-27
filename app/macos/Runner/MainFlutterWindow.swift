import Cocoa
import FlutterMacOS

final class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    contentViewController = flutterViewController
    title = AppDelegate.appName
    contentMinSize = NSSize(width: 420, height: 640)
    let screen = screen?.visibleFrame.size ?? frame.size
    setContentSize(
      NSSize(width: min(1180, screen.width - 40), height: min(780, screen.height - 80)))
    center()
    setFrameAutosaveName("GR Photo")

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

    super.awakeFromNib()
  }
}
