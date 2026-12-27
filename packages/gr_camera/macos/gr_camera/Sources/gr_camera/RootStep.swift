import Foundation
import Security

/// One root process of the pairing setting: a fixed script, started after
/// the user approved it in the prompt where macOS names this app, and
/// joined to the app by a socket.
///
/// The process lives as long as the socket or the script's own time limit,
/// so nothing that runs as root outlasts the app. What the script does is in
/// `PairingSettingScript`; research/macos-desktop.md §3.
final class RootStep {
  enum Failure: Error {
    /// The user cancelled the prompt, or macOS refused the approval.
    case declined(OSStatus)
    /// macOS no longer offers a way to start a root process like this.
    case unavailable
    case failed(String, OSStatus)
  }

  /// The user's approval. Rights end with this object, so a later step has
  /// to ask again.
  private final class Approval {
    let reference: AuthorizationRef

    init(reference: AuthorizationRef) {
      self.reference = reference
    }

    deinit {
      AuthorizationFree(reference, [.destroyRights])
    }
  }

  /// `AuthorizationExecuteWithPrivileges`, which the SDK hides from Swift.
  /// It is deprecated, but the only call that keeps a two-way connection to
  /// the root process without leaving a helper installed.
  private typealias Execute = @convention(c) (
    AuthorizationRef, UnsafePointer<CChar>, AuthorizationFlags,
    UnsafePointer<UnsafeMutablePointer<CChar>?>,
    UnsafeMutablePointer<UnsafeMutablePointer<FILE>?>
  ) -> OSStatus

  private let connection: UnsafeMutablePointer<FILE>

  /// [connection]'s socket. `fileno` would wait for the lock [read] holds.
  private let socket: Int32

  private init(connection: UnsafeMutablePointer<FILE>) {
    self.connection = connection
    socket = fileno(connection)
  }

  /// Asks for the user's approval, then starts [script] with [arguments].
  /// Blocks until the user has answered, so never on the main queue. macOS
  /// words the prompt by itself and names the app in it.
  static func start(script: String, arguments: [String]) throws -> RootStep {
    let anyLibrary = UnsafeMutableRawPointer(bitPattern: -2)  // RTLD_DEFAULT
    guard let symbol = dlsym(anyLibrary, "AuthorizationExecuteWithPrivileges") else {
      throw Failure.unavailable
    }
    let execute = unsafeBitCast(symbol, to: Execute.self)
    let approval = try askApproval()

    // `env -i` keeps out the environment the app was started with, which
    // another program could have chosen.
    let command =
      ["-i", "PATH=/usr/bin:/bin:/usr/sbin:/sbin", "/bin/zsh", "-f", "-c", script, "gr-photo"]
      + arguments
    var argv = command.map { strdup($0) } + [nil]
    defer { argv.forEach { free($0) } }
    // A dispatch queue's thread blocks signals, and the process would
    // inherit that: macOS couldn't ask it to end when it shuts down.
    var allowed = sigset_t()
    var blocked = sigset_t()
    pthread_sigmask(SIG_SETMASK, &allowed, &blocked)
    defer { pthread_sigmask(SIG_SETMASK, &blocked, nil) }
    var pipe: UnsafeMutablePointer<FILE>?
    let status = withExtendedLifetime(approval) {
      execute(approval.reference, "/usr/bin/env", [], &argv, &pipe)
    }
    if status == errAuthorizationCanceled { throw Failure.declined(status) }
    guard status == errAuthorizationSuccess, let pipe else {
      throw Failure.failed("AuthorizationExecuteWithPrivileges", status)
    }
    // A copy of the socket in another child of the app would keep the root
    // process waiting after the app has gone.
    _ = fcntl(fileno(pipe), F_SETFD, FD_CLOEXEC)
    var on: Int32 = 1
    setsockopt(fileno(pipe), SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    return RootStep(connection: pipe)
  }

  private static func askApproval() throws -> Approval {
    var reference: AuthorizationRef?
    let created = AuthorizationCreate(nil, nil, [], &reference)
    guard created == errAuthorizationSuccess, let reference else {
      throw Failure.failed("AuthorizationCreate", created)
    }
    let approval = Approval(reference: reference)
    let status = kAuthorizationRightExecute.withCString { right in
      var item = AuthorizationItem(name: right, valueLength: 0, value: nil, flags: 0)
      return withUnsafeMutablePointer(to: &item) { item in
        var rights = AuthorizationRights(count: 1, items: item)
        return AuthorizationCopyRights(
          reference, &rights, nil, [.interactionAllowed, .extendRights, .preAuthorize], nil)
      }
    }
    switch status {
    case errAuthorizationSuccess: return approval
    case errAuthorizationCanceled, errAuthorizationDenied: throw Failure.declined(status)
    default: throw Failure.failed("AuthorizationCopyRights", status)
    }
  }

  /// Tells the script to finish. All it can do is restore the setting.
  func finish() {
    _ = write(socket, "\n", 1)
  }

  /// Reads the script's output line by line on a queue of its own until the
  /// process has ended. Its first line is `pid <n>`. Both callbacks come on
  /// the main queue, and after [onEnd] nothing may be called. Call once.
  func read(onLine: @escaping (String) -> Void, onEnd: @escaping () -> Void) {
    DispatchQueue(label: "io.jeph.grphoto.root-step").async { [self] in
      var process: pid_t?
      var buffer = [CChar](repeating: 0, count: 1024)
      while fgets(&buffer, Int32(buffer.count), connection) != nil {
        let line = String(cString: buffer).trimmingCharacters(in: .newlines)
        if process == nil, line.hasPrefix("pid ") { process = pid_t(line.dropFirst(4)) }
        DispatchQueue.main.async { onLine(line) }
      }
      if let process { waitpid(process, nil, 0) }
      DispatchQueue.main.async {
        // Here, so that [finish] never writes to a descriptor that has been
        // closed and given to something else.
        fclose(self.connection)
        onEnd()
      }
    }
  }
}
