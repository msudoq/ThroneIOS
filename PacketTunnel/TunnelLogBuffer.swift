import Foundation
import ThroneCore

/// Thread-safe ring buffer + file logger implementing `MobileLogSinkProtocol` for `PacketTunnel`.
final class TunnelLogBuffer: NSObject, MobileLogSinkProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []
    private let maxLines = 1500
    private let maxFileBytes: UInt64 = 512 * 1024
    private let logURL: URL
    private let formatter: DateFormatter

    override init() {
        self.logURL = AppEnvironment.logsDirectory.appendingPathComponent("tunnel.log")
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "HH:mm:ss"
        self.formatter = df
        super.init()
    }

    func write(_ level: Int32, message: String?) {
        guard let raw = message?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return }
        let tag = levelTag(level)
        let entry = "[\(formatter.string(from: Date()))] [\(tag)] \(raw)"

        lock.lock()
        lines.append(entry)
        if lines.count > maxLines {
            lines.removeFirst(lines.count - maxLines)
        }
        appendToFileUnlocked(entry + "\n")
        lock.unlock()
    }

    func appendLocal(_ message: String) {
        write(MobileLogLevelInfo, message: message)
    }

    func recentLines(maxLines limit: Int) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        guard limit > 0, lines.count > limit else { return lines }
        return Array(lines.suffix(limit))
    }

    func clear() {
        lock.lock()
        lines.removeAll(keepingCapacity: false)
        try? Data().write(to: logURL, options: .atomic)
        lock.unlock()
    }

    private func appendToFileUnlocked(_ text: String) {
        guard let data = text.data(using: .utf8) else { return }
        if FileManager.default.fileExists(atPath: logURL.path) {
            if let attrs = try? FileManager.default.attributesOfItem(atPath: logURL.path),
               let size = attrs[.size] as? UInt64, size > maxFileBytes {
                try? data.write(to: logURL, options: .atomic)
                return
            }
            if let handle = try? FileHandle(forWritingTo: logURL) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
            }
        } else {
            try? data.write(to: logURL, options: .atomic)
        }
    }

    private func levelTag(_ level: Int32) -> String {
        switch level {
        case MobileLogLevelTrace: return "TRACE"
        case MobileLogLevelDebug: return "DEBUG"
        case MobileLogLevelInfo: return "INFO"
        case MobileLogLevelWarn: return "WARN"
        case MobileLogLevelError: return "ERROR"
        case MobileLogLevelFatal: return "FATAL"
        case MobileLogLevelPanic: return "PANIC"
        default: return "LOG"
        }
    }
}
