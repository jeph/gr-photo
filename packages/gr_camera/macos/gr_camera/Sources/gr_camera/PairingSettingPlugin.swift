import FlutterMacOS

/// `io.jeph.grphoto/pairing-setting`: the Bluetooth setting a Mac needs
/// while it pairs with a camera (research/macos-desktop.md §1 and §3),
/// which only root can change.
///
/// `turnOn` and `putBack` answer once the user has approved the root step
/// or not; what the step then does arrives as `line` calls, and `ended` when
/// it is over. Runs on the main queue.
final class PairingSettingPlugin {
  /// Where bluetoothd looks the setting up.
  private static let domain = "com.apple.MobileBluetooth.debug" as CFString
  private static let recordKey = "pairingSettingRecord"

  private let channel: FlutterMethodChannel
  private let log: NativeLog

  /// The user is being asked, or [step] runs.
  private var isBusy = false
  private var step: RootStep?

  /// Answers [channel] for as long as the channel's engine runs.
  init(channel: FlutterMethodChannel, log: NativeLog) {
    self.channel = channel
    self.log = log
    channel.setMethodCallHandler { call, result in self.handle(call, result: result) }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "value":
      result(Self.value())
    case "isHeld":
      result(Self.isHeld())
    case "record":
      result(UserDefaults.standard.dictionary(forKey: Self.recordKey))
    case "setRecord":
      UserDefaults.standard.set(call.arguments as? [String: Int], forKey: Self.recordKey)
      // On disk before the setting changes: the app may not live to do it.
      UserDefaults.standard.synchronize()
      result(nil)
    case "turnOn":
      guard let leftover = call.arguments as? [String: Int] else {
        return start(["pair"], result)
      }
      startWith(leftover, "pair", result)
    case "putBack":
      startWith(call.arguments as? [String: Int] ?? [:], "remove", result)
    case "finish":
      log("pairing setting: finish")
      step?.finish()
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private static func value() -> Int? {
    CFPreferencesSynchronize(domain, kCFPreferencesAnyUser, kCFPreferencesCurrentHost)
    let le = CFPreferencesCopyValue(
      "LE" as CFString, domain, kCFPreferencesAnyUser, kCFPreferencesCurrentHost)
    return (le as? [String: Any])?["OverrideInitiatorKeys"] as? Int
  }

  /// Whether a root step runs, of this copy of the app or any other.
  private static func isHeld() -> Bool {
    let file = open(PairingSettingScript.lock, O_RDONLY | O_CLOEXEC)
    guard file >= 0 else { return false }
    defer { close(file) }
    var lock = flock()
    lock.l_type = Int16(F_WRLCK)
    lock.l_whence = Int16(SEEK_SET)
    return fcntl(file, F_GETLK, &lock) == 0 && lock.l_type != Int16(F_UNLCK)
  }

  /// Starts [action] with the value to put back. The value comes from a
  /// file any program of the user can write, so root only gets a number the
  /// setting could have had, and never the one that turns it on.
  private func startWith(
    _ leftover: [String: Int], _ action: String, _ result: @escaping FlutterResult
  ) {
    let previous = leftover["previous"]
    if let previous, !(0...255).contains(previous) || previous == 1 {
      return result(FlutterError(code: "invalid", message: "previous \(previous)", details: nil))
    }
    start([action, previous.map(String.init) ?? ""], result)
  }

  private func start(_ arguments: [String], _ result: @escaping FlutterResult) {
    guard !isBusy else {
      return result(FlutterError(code: "busy", message: "a root step runs already", details: nil))
    }
    isBusy = true
    log("pairing setting: asking to run \(arguments)")
    // Blocks until the user has answered.
    DispatchQueue.global(qos: .userInitiated).async {
      let started = Result {
        try RootStep.start(script: PairingSettingScript.text, arguments: arguments)
      }
      DispatchQueue.main.async {
        switch started {
        case .success(let step):
          self.log("pairing setting: approved")
          result(nil)
          self.follow(step)
        case .failure(let error):
          self.isBusy = false
          self.log("pairing setting: \(error)")
          result(Self.flutterError(error))
        }
      }
    }
  }

  private func follow(_ step: RootStep) {
    self.step = step
    step.read(
      onLine: { line in
        self.log("pairing setting: \(line)")
        self.channel.invokeMethod("line", arguments: line)
      },
      onEnd: {
        self.log("pairing setting: ended")
        self.step = nil
        self.isBusy = false
        self.channel.invokeMethod("ended", arguments: nil)
      })
  }

  private static func flutterError(_ error: Error) -> FlutterError {
    let code =
      switch error {
      case RootStep.Failure.declined: "declined"
      default: "unavailable"
      }
    return FlutterError(code: code, message: "\(error)", details: nil)
  }
}
