import Flutter

/// `io.jeph.grphoto/map`: fetches what the map draws with Apple's own HTTP
/// client.
///
/// MapLibre's client opens plain sockets. URLSession lets iOS choose the
/// connection of each request, so that it can take mobile data while the
/// phone is on a camera's Wi-Fi, which has no internet
/// (research/protocol/connection-lifecycle.md §9).
enum MapPlugin {
  /// MapLibre keeps nothing it did not fetch itself; the privacy policy
  /// names this size.
  private static let cacheBytes = 50 * 1024 * 1024

  private static let session: URLSession = {
    let configuration = URLSessionConfiguration.default
    configuration.urlCache = URLCache(
      memoryCapacity: 0, diskCapacity: cacheBytes, diskPath: "map")
    configuration.httpCookieStorage = nil
    // In place of the phone's languages, which iOS would send.
    configuration.httpAdditionalHeaders = ["Accept-Language": "*"]
    return URLSession(configuration: configuration)
  }()

  static func register(with registrar: FlutterPluginRegistrar) {
    FlutterMethodChannel(name: "io.jeph.grphoto/map", binaryMessenger: registrar.messenger())
      .setMethodCallHandler { call, result in
        switch call.method {
        case "fetch":
          fetch(call.arguments, result)
        default:
          result(FlutterMethodNotImplemented)
        }
      }
  }

  /// Answers with the bytes at the URL, or nil when the server has none there.
  private static func fetch(_ arguments: Any?, _ result: @escaping FlutterResult) {
    guard let arguments = arguments as? [String: Any],
      let url = (arguments["url"] as? String).flatMap(URL.init(string:)),
      let userAgent = arguments["userAgent"] as? String
    else {
      result(FlutterError(code: "arguments", message: "url and userAgent", details: nil))
      return
    }
    var request = URLRequest(url: url)
    request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
    session.dataTask(with: request) { data, response, error in
      let answer = answer(data, response as? HTTPURLResponse, error)
      DispatchQueue.main.async { result(answer) }
    }.resume()
  }

  private static func answer(_ data: Data?, _ response: HTTPURLResponse?, _ error: Error?) -> Any? {
    guard let data, let response else {
      return FlutterError(code: "fetch", message: error?.localizedDescription, details: nil)
    }
    switch response.statusCode {
    case 200..<300:
      return FlutterStandardTypedData(bytes: data)
    case 404:
      return nil
    default:
      return FlutterError(code: "fetch", message: "HTTP \(response.statusCode)", details: nil)
    }
  }
}
