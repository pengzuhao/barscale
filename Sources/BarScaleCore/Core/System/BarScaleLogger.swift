import Foundation

/// 轻量本地诊断日志（写入 /tmp/barscale.log，便于实机排障，单次启动截断防止膨胀）
public enum BarScaleLogger {
    private static let logURL = URL(fileURLWithPath: "/tmp/barscale.log")
    private static let queue = DispatchQueue(label: "com.barscale.logger")

    public static func reset() {
        queue.async {
            let header = "=== BarScale session started at \(ISO8601DateFormatter().string(from: Date())) ===\n"
            try? header.data(using: .utf8)?.write(to: logURL)
        }
    }

    public static func log(_ message: String) {
        let line = "[\(ISO8601DateFormatter().string(from: Date()))] \(message)\n"
        queue.async {
            guard let data = line.data(using: .utf8) else { return }
            if FileManager.default.fileExists(atPath: logURL.path),
               let handle = try? FileHandle(forWritingTo: logURL) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
            } else {
                try? data.write(to: logURL)
            }
        }
    }
}
