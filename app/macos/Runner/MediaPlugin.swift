import Cocoa
import FlutterMacOS

/// `io.jeph.grphoto/media`: copies one shot into a folder, and shows it. `album` is a
/// folder of that name in the user's Pictures folder, `folder` one the user
/// picked. Nothing goes to the Photos app. GR Photo is not sandboxed, so a
/// picked folder's id is its path and there is no access to keep or forget.
final class MediaPlugin: NSObject, FlutterPlugin {
  private struct ShotFile {
    let url: URL
    let name: String
  }

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "io.jeph.grphoto/media", binaryMessenger: registrar.messenger)
    registrar.addMethodCallDelegate(MediaPlugin(), channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "saveShot":
      saveShot(call.arguments as? [String: Any], result: result)
    case "pickFolder":
      pickFolder(result: result)
    case "forgetFolder":
      result(nil)
    case "showFolder":
      showFolder(call.arguments as? [String: Any], result: result)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func saveShot(_ args: [String: Any]?, result: @escaping FlutterResult) {
    let given = args?["files"] as? [[String: Any]] ?? []
    let files = given.compactMap { file -> ShotFile? in
      guard let path = file["path"] as? String, let name = file["name"] as? String else {
        return nil
      }
      return ShotFile(url: URL(fileURLWithPath: path), name: name)
    }
    guard let folder = Self.folder(args) else {
      result(Self.failed("saveShot needs an album or a folder"))
      return
    }
    guard !files.isEmpty, files.count == given.count else {
      result(Self.failed("saveShot needs files with path and name"))
      return
    }
    let mayCreate = args?["album"] != nil
    DispatchQueue.global(qos: .userInitiated).async {
      let error = Self.save(files, in: folder, creating: mayCreate)
      DispatchQueue.main.async { result(error) }
    }
  }

  /// Opens the folder that shots are saved to in the Finder. An album's is
  /// there before anything was saved to it, as `saveShot` would create it.
  private func showFolder(_ args: [String: Any]?, result: @escaping FlutterResult) {
    guard let folder = Self.folder(args) else {
      result(Self.failed("showFolder needs an album or a folder"))
      return
    }
    if let error = Self.ensure(folder, creating: args?["album"] != nil) {
      result(error)
      return
    }
    result(
      NSWorkspace.shared.open(folder)
        ? nil : Self.failed("the Finder did not open \(folder.path)"))
  }

  /// The folder `album` or `folder` names; nil when there is not one of them.
  private static func folder(_ args: [String: Any]?) -> URL? {
    switch (args?["album"] as? String, args?["folder"] as? String) {
    case (let album?, nil):
      FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Pictures", isDirectory: true)
        .appendingPathComponent(album, isDirectory: true)
    case (nil, let picked?):
      URL(fileURLWithPath: picked, isDirectory: true)
    default:
      nil
    }
  }

  /// Shows the system's folder picker. The answer is `{id, name}` for the
  /// folder picked, or nil when the picker was left without one.
  private func pickFolder(result: @escaping FlutterResult) {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = true
    panel.begin { response in
      guard response == .OK, let folder = panel.url else {
        result(nil)
        return
      }
      result(["id": folder.path, "name": Self.displayPath(folder)])
    }
  }

  /// `folder` as the Finder names it and the folders around it, from the
  /// user's home folder or its disk on: `Pictures/Card`.
  private static func displayPath(_ folder: URL) -> String {
    let manager = FileManager.default
    let home = manager.homeDirectoryForCurrentUser.path
    let names = manager.componentsToDisplay(forPath: folder.path) ?? []
    let inHome = folder.path.hasPrefix(home + "/")
    let above = inHome ? (manager.componentsToDisplay(forPath: home) ?? []).count : 0
    guard names.count > above else { return manager.displayName(atPath: folder.path) }
    return names.dropFirst(above).joined(separator: "/")
  }

  /// Checks that `folder` is there, or creates it when it may.
  private static func ensure(_ folder: URL, creating: Bool) -> FlutterError? {
    let manager = FileManager.default
    var isDirectory: ObjCBool = false
    if !manager.fileExists(atPath: folder.path, isDirectory: &isDirectory), creating {
      do {
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        isDirectory = true
      } catch {
        return failed("creating \(folder.path) failed: \(error.localizedDescription)")
      }
    }
    guard isDirectory.boolValue else {
      return FlutterError(
        code: "folderUnavailable", message: "\(folder.path) is not there", details: nil)
    }
    return nil
  }

  /// Copies `files` into `folder` under their names, never over a file that
  /// is there: when one of the names is taken, every file of the shot gets
  /// the same ` (1)`, ` (2)`, … before its extension, so a RAW+JPEG pair
  /// keeps one base name. What was copied is removed when a later file
  /// fails.
  private static func save(
    _ files: [ShotFile], in folder: URL, creating: Bool
  ) -> FlutterError? {
    let manager = FileManager.default
    if let error = ensure(folder, creating: creating) { return error }
    func destination(_ file: ShotFile, _ number: Int) -> URL {
      guard number > 0 else { return folder.appendingPathComponent(file.name) }
      let name = file.name as NSString
      return folder.appendingPathComponent(
        "\(name.deletingPathExtension) (\(number)).\(name.pathExtension)")
    }
    var number = 0
    while files.contains(where: { manager.fileExists(atPath: destination($0, number).path) }) {
      number += 1
    }
    var copied: [URL] = []
    do {
      for file in files {
        let target = destination(file, number)
        try manager.copyItem(at: file.url, to: target)
        copied.append(target)
      }
      return nil
    } catch {
      for url in copied { try? manager.removeItem(at: url) }
      return failed("saving to \(folder.path) failed: \(error.localizedDescription)")
    }
  }

  private static func failed(_ message: String) -> FlutterError {
    FlutterError(code: "failed", message: message, details: nil)
  }
}
