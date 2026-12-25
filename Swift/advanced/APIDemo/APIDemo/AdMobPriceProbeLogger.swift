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
    logLines([message])
  }

  /// 批量日志只打开一次文件并按顺序写入，降低大量对象图日志丢失的概率。
  func logLines(_ messages: [String]) {
    guard !messages.isEmpty else { return }
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let timestamp = formatter.string(from: Date())
    let thread = Thread.isMainThread ? "main" : "bg"
    let lines = messages.map { "[\(timestamp)] [\(thread)] [AdMobProbe] \($0)" }
    for line in lines {
      NSLog("%@", line)
    }
    let payload = (lines.joined(separator: "\n") + "\n").data(using: .utf8)

    queue.async { [fileURL, payload] in
      guard let payload else { return }
      if let handle = try? FileHandle(forWritingTo: fileURL) {
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: payload)
      }
    }
  }
}
