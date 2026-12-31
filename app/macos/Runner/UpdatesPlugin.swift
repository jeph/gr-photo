import FlutterMacOS
import Sparkle

/// `io.jeph.grphoto/updates` (`PlatformAppUpdater`) on a Mac. Sparkle finds,
/// downloads, verifies and installs a release; GR Photo shows how that goes
/// and has the user decide, so this is Sparkle's user interface as well.
///
/// A release found by itself is downloaded in silence and installed when the
/// app quits. Without automatic downloads, or when installing takes the user's
/// approval, it waits for the user to ask for it.
@MainActor
final class UpdatesPlugin: NSObject {
  private static let releaseKey = "grphoto.update.release"
  private static let interruptedKey = "grphoto.update.interrupted"

  private let channel: FlutterMethodChannel
  private let defaults = UserDefaults.standard
  private lazy var updater = SPUUpdater(
    hostBundle: .main, applicationBundle: .main, userDriver: self, delegate: self)
  private var started = false

  /// `UpdateAction` and `UpdateFailure`, as the channel names them.
  private var action: String?
  private var failure: String?
  private var percent: Int?
  private var expected: UInt64 = 0
  private var received: UInt64 = 0

  /// The release that is found next is to be downloaded, as the user asked.
  private var wanted = false

  /// The last check or download did not get through, before the app quit or
  /// since. The Mac may have been on the camera's Wi-Fi, which has no
  /// internet; Sparkle would wait another day.
  private var interrupted: Bool {
    get { defaults.bool(forKey: Self.interruptedKey) }
    set { defaults.set(newValue, forKey: Self.interruptedKey) }
  }

  /// Quits, installs the downloaded release and opens it; null until there is
  /// one. The user can refuse to quit and ask again.
  private var installNow: (() -> Void)?

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "io.jeph.grphoto/updates", binaryMessenger: messenger)
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { return result(nil) }
      handle(call, result: result)
    }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    start()
    switch call.method {
    case "status":
      break
    case "resume":
      if interrupted, updater.automaticallyChecksForUpdates, !updater.sessionInProgress {
        updater.checkForUpdatesInBackground()
      }
    case "configure":
      let values = call.arguments as? [String: Bool]
      updater.automaticallyChecksForUpdates = values?["checks"] != false
      updater.automaticallyDownloadsUpdates = values?["downloads"] != false
    case "check":
      check(downloading: updater.automaticallyDownloadsUpdates)
    case "download":
      check(downloading: true)
    case "install":
      installNow?()
    default:
      return result(FlutterMethodNotImplemented)
    }
    result(status)
  }

  private func start() {
    guard !started else { return }
    started = true
    do {
      try updater.start()
    } catch {
      fail("CHECK", error)
    }
  }

  private func check(downloading: Bool) {
    guard updater.canCheckForUpdates else { return }
    wanted = downloading
    updater.checkForUpdates()
  }

  private var status: [String: Any] {
    var status: [String: Any] = [
      "checks": updater.automaticallyChecksForUpdates,
      "downloads": updater.automaticallyDownloadsUpdates,
      "ready": installNow != nil,
    ]
    status["action"] = action
    status["percent"] = percent
    status["error"] = failure
    guard let release else {
      status["current"] =
        updater.lastUpdateCheckDate != nil && action == nil && failure == nil && !interrupted
      return status
    }
    status["version"] = release.version
    status["size"] = release.size
    return status
  }

  /// The release found last, while it is newer than this app. It is kept, as
  /// Sparkle looks only once a day.
  private var release: (version: String, build: String, size: Int)? {
    get {
      guard let saved = defaults.dictionary(forKey: Self.releaseKey),
        let version = saved["version"] as? String,
        let build = saved["build"] as? String,
        let size = saved["size"] as? Int,
        let own = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
        SUStandardVersionComparator.default.compareVersion(build, toVersion: own)
          == .orderedDescending
      else { return nil }
      return (version, build, size)
    }
    set {
      defaults.set(
        newValue.map { ["version": $0.version, "build": $0.build, "size": $0.size] as [String: Any] },
        forKey: Self.releaseKey)
    }
  }

  private func changed() {
    channel.invokeMethod("changed", arguments: nil)
  }

  private func begin(_ action: String) {
    self.action = action
    failure = nil
    percent = nil
    expected = 0
    received = 0
    changed()
  }

  private func ready(_ install: @escaping () -> Void) {
    interrupted = false
    action = nil
    percent = nil
    installNow = install
    changed()
  }

  private func fail(_ failure: String, _ error: Error) {
    self.failure = failure
    channel.invokeMethod("log", arguments: "Update failed (\(failure)): \(error)")
  }
}

extension UpdatesPlugin: SPUUpdaterDelegate {
  func updater(_ updater: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
    interrupted = true
    begin("CHECK")
  }

  func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
    release = (item.displayVersionString, item.versionString, Int(item.contentLength))
    changed()
  }

  func updaterDidNotFindUpdate(_ updater: SPUUpdater) {
    release = nil
  }

  func updater(
    _ updater: SPUUpdater, willDownloadUpdate item: SUAppcastItem, with request: NSMutableURLRequest
  ) {
    begin("DOWNLOAD")
  }

  func updater(_ updater: SPUUpdater, willExtractUpdate item: SUAppcastItem) {
    begin("VERIFY")
  }

  /// Taken over, so that "Install and restart" works at once and without the
  /// internet. Sparkle installs it all the same when the app quits.
  func updater(
    _ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
    immediateInstallationBlock immediateInstallHandler: @escaping () -> Void
  ) -> Bool {
    ready(immediateInstallHandler)
    return true
  }

  func updater(
    _ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?
  ) {
    let stopped = action
    action = nil
    percent = nil
    wanted = false
    installNow = nil
    interrupted = false
    if let error, !Self.isExpected(error) {
      switch stopped {
      case _ where Self.isMisplaced(error):
        fail("LOCATION", error)
      case "CHECK", "DOWNLOAD":
        interrupted = true
        fail(stopped ?? "", error)
      case "VERIFY":
        fail("INVALID", error)
      default:
        fail("INSTALL", error)
      }
    }
    changed()
  }

  /// How a cycle ends without anything being wrong.
  private static func isExpected(_ error: Error) -> Bool {
    matches(error, [.noUpdateError, .installationCanceledError, .installationAuthorizeLaterError])
  }

  /// The app runs from its disk image or from where it was downloaded to,
  /// which macOS keeps read-only.
  private static func isMisplaced(_ error: Error) -> Bool {
    matches(error, [.runningFromDiskImageError, .runningTranslocated])
  }

  private static func matches(_ error: Error, _ codes: [SUError]) -> Bool {
    let error = error as NSError
    return error.domain == SUSparkleErrorDomain
      && codes.contains { Int($0.rawValue) == error.code }
  }
}

extension UpdatesPlugin: SPUUserDriver {
  /// Not asked: `SUEnableAutomaticChecks` answers it.
  func show(
    _ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void
  ) {
    reply(SUUpdatePermissionResponse(automaticUpdateChecks: true, sendSystemProfile: false))
  }

  func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {}

  /// Dismissed, the release is found again once the user asks for it.
  func showUpdateFound(
    with appcastItem: SUAppcastItem, state: SPUUserUpdateState,
    reply: @escaping (SPUUserUpdateChoice) -> Void
  ) {
    reply(wanted && !appcastItem.isInformationOnlyUpdate ? .install : .dismiss)
  }

  func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}

  func showUpdateReleaseNotesFailedToDownloadWithError(_ error: any Error) {}

  func showUpdateNotFoundWithError(_ error: any Error, acknowledgement: @escaping () -> Void) {
    acknowledgement()
  }

  /// `didFinishUpdateCycleFor` tells of it.
  func showUpdaterError(_ error: any Error, acknowledgement: @escaping () -> Void) {
    acknowledgement()
  }

  func showDownloadInitiated(cancellation: @escaping () -> Void) {}

  func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) {
    expected = expectedContentLength
  }

  func showDownloadDidReceiveData(ofLength length: UInt64) {
    received += length
    guard expected > 0 else { return }
    let percent = Int(min(received, expected) * 100 / expected)
    guard percent != self.percent else { return }
    self.percent = percent
    changed()
  }

  func showDownloadDidStartExtractingUpdate() {}

  func showExtractionReceivedProgress(_ progress: Double) {}

  /// Left unanswered, Sparkle installs it when the app quits.
  func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
    ready { reply(.install) }
  }

  func showInstallingUpdate(
    withApplicationTerminated applicationTerminated: Bool,
    retryTerminatingApplication: @escaping () -> Void
  ) {
    if !applicationTerminated { ready(retryTerminatingApplication) }
  }

  func showUpdateInstalledAndRelaunched(
    _ relaunched: Bool, acknowledgement: @escaping () -> Void
  ) {
    acknowledgement()
  }

  func dismissUpdateInstallation() {}
}
