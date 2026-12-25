import Foundation

/// 临时探针日志器：同时写入 NSLog 和 App Documents，避免 syslog 截断。
final class AdMobPriceProbeLogger {
  static let shared = AdMobPriceProbeLogger()

  private let queue = DispatchQueue(label: "com.google.APIDemo.admob-probe-log")

  let fileURL: URL = {
    let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    return documents.appendingPathComponent("admob-probe.log")
  }()

  private init() {}

  func reset() {
    queue.sync {
      try? FileManager.default.removeItem(at: fileURL)
      FileManager.default.createFile(atPath: fileURL.path, contents: nil)
    }
  }

  func log(_ message: String) {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let timestamp = formatter.string(from: Date())
    let thread = Thread.isMainThread ? "main" : "bg"
    let line = "[\(timestamp)] [\(thread)] [AdMobProbe] \(message)"
    NSLog("%@", line)

    queue.async { [fileURL] in
      guard let data = (line + "\n").data(using: .utf8) else { return }
      if let handle = try? FileHandle(forWritingTo: fileURL) {
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: data)
      }
    }
  }

  func logLines(_ lines: [String]) {
    for line in lines {
      log(line)
    }
  }
}
