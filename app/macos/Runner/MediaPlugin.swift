import Cocoa
import FlutterMacOS

/// `io.jeph.grphoto/media`: copies one shot into a folder. `album` is a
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
    let folder: URL
    switch (args?["album"] as? String, args?["folder"] as? String) {
    case (let album?, nil):
      folder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Pictures", isDirectory: true)
        .appendingPathComponent(album, isDirectory: true)
    case (nil, let picked?):
      folder = URL(fileURLWithPath: picked, isDirectory: true)
    default:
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
      result(["id": folder.path, "name": FileManager.default.displayName(atPath: folder.path)])
    }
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
