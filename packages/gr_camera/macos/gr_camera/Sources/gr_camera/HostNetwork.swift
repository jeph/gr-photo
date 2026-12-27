import CoreWLAN
import FlutterMacOS
import Network
import SystemConfiguration

/// `io.jeph.grphoto/host-network`: the Mac's network connections, for
/// `MacWifiControl` in Dart, which joins the camera's network and decides
/// everything. `read` answers with the connections as they are and from then
/// on `changed` reports each change. None of this asks for Location access.
final class HostNetwork {
  /// The camera networks joined and not settled yet, in the app's own
  /// settings, which outlive a crash.
  private static let leftoversKey = "cameraNetworks"

  private let channel: FlutterMethodChannel
  private let log: NativeLog
  /// Orders the snapshots, which ask other processes and so stay off the
  /// main queue.
  private let snapshots = DispatchQueue(label: "io.jeph.grphoto.host-network")
  /// The keychain can keep its caller waiting, and the snapshots don't wait
  /// for it.
  private let keychain = DispatchQueue(label: "io.jeph.grphoto.host-network.keychain")

  /// Satisfied while an interface that isn't Wi-Fi has a usable route. A VPN
  /// (`other`) has none of its own.
  private let otherPaths = NWPathMonitor(prohibitedInterfaceTypes: [.wifi, .loopback, .other])
  private var addresses: SCDynamicStore?
  /// Nil until `otherPaths` has reported for the first time.
  private var isOnlineWithoutWifi: Bool?
  /// `read` calls waiting for that.
  private var waiting: [FlutterResult] = []
  /// Held while the camera's Wi-Fi is in use.
  private var activity: NSObjectProtocol?

  /// Answers [channel] for as long as the channel's engine runs.
  init(channel: FlutterMethodChannel, log: NativeLog) {
    self.channel = channel
    self.log = log
    channel.setMethodCallHandler { call, result in self.handle(call, result: result) }
  }

  deinit {
    otherPaths.cancel()
    if let addresses { SCDynamicStoreSetDispatchQueue(addresses, nil) }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "read":
      read(result: result)
    case "setActive":
      setActive(call.arguments as? Bool ?? false)
      result(nil)
    case "remember":
      if let ssid = call.arguments as? String, !leftovers.contains(ssid) {
        leftovers.append(ssid)
      }
      result(nil)
    case "leftovers":
      result(leftovers)
    case "settle":
      leftovers.removeAll { $0 == call.arguments as? String }
      result(nil)
    case "deletePasswords":
      deletePasswords(of: call.arguments as? String ?? "", result: result)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: Connections

  private func read(result: @escaping FlutterResult) {
    guard let isOnlineWithoutWifi else {
      waiting.append(result)
      if waiting.count == 1 { watch() }
      return
    }
    snapshot(online: isOnlineWithoutWifi, then: result)
  }

  private func watch() {
    otherPaths.pathUpdateHandler = { [weak self] path in
      self?.otherPathsChanged(online: path.status == .satisfied)
    }
    otherPaths.start(queue: .main)

    var context = SCDynamicStoreContext(
      version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil,
      copyDescription: nil)
    // `deinit` ends the callbacks, which run on the main queue like it.
    let changed: SCDynamicStoreCallBack = { _, _, info in
      guard let info else { return }
      Unmanaged<HostNetwork>.fromOpaque(info).takeUnretainedValue().report()
    }
    guard let store = SCDynamicStoreCreate(nil, "GR Photo" as CFString, changed, &context),
      SCDynamicStoreSetNotificationKeys(store, nil, Self.addressKeys),
      SCDynamicStoreSetDispatchQueue(store, .main)
    else {
      log("address changes are not reported: \(String(cString: SCErrorString(SCError())))")
      return
    }
    addresses = store
  }

  private func otherPathsChanged(online: Bool) {
    guard online != isOnlineWithoutWifi else { return }
    isOnlineWithoutWifi = online
    guard waiting.isEmpty else {
      for result in waiting { snapshot(online: online, then: result) }
      waiting = []
      return
    }
    report()
  }

  private func report() {
    guard let isOnlineWithoutWifi else { return }
    snapshot(online: isOnlineWithoutWifi) { [weak self] in
      self?.channel.invokeMethod("changed", arguments: $0)
    }
  }

  private func snapshot(online: Bool, then done: @escaping (Any?) -> Void) {
    snapshots.async {
      let wifi = CWWiFiClient.shared().interface()
      let wifiState = wifi?.interfaceName.map { name -> [String: Any] in
        ["interface": name, "on": wifi?.powerOn() ?? false]
      }
      let snapshot: [String: Any] = [
        "wifi": wifiState ?? NSNull(),
        "online": online,
        "interfaces": Self.interfaces(),
      ]
      DispatchQueue.main.async { done(snapshot) }
    }
  }

  /// Which interface has which addresses.
  private static let addressKeys = ["State:/Network/Interface/[^/]+/IPv4"] as CFArray

  private static func interfaces() -> [[String: Any]] {
    let state = SCDynamicStoreCopyMultiple(nil, nil, addressKeys) as? [String: [String: Any]] ?? [:]
    return state.compactMap { key, value in
      let path = key.split(separator: "/")
      guard path.count == 5,
        let addresses = value[kSCPropNetIPv4Addresses as String] as? [String]
      else { return nil }
      return ["name": String(path[3]), "addresses": addresses]
    }
  }

  // MARK: While joined

  private func setActive(_ active: Bool) {
    guard active != (activity != nil) else { return }
    if let activity {
      ProcessInfo.processInfo.endActivity(activity)
      self.activity = nil
    } else {
      activity = ProcessInfo.processInfo.beginActivity(
        options: .userInitiatedAllowingIdleSystemSleep, reason: "Using a camera's Wi-Fi")
    }
  }

  // MARK: Afterwards

  private var leftovers: [String] {
    get { UserDefaults.standard.stringArray(forKey: Self.leftoversKey) ?? [] }
    set { UserDefaults.standard.set(newValue, forKey: Self.leftoversKey) }
  }

  /// `networksetup` stores the password twice: through macOS's Wi-Fi agent
  /// (`user`) and, for a user who is not root, in the login keychain
  /// (`system`). Answers with both `OSStatus`es.
  private func deletePasswords(of ssid: String, result: @escaping FlutterResult) {
    keychain.async {
      let statuses = [
        "user": CWKeychainDeleteWiFiPassword(.user, Data(ssid.utf8)),
        "system": CWKeychainDeleteWiFiPassword(.system, Data(ssid.utf8)),
      ]
      DispatchQueue.main.async { result(statuses) }
    }
  }
}
