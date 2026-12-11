import SwiftUI

public extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r, g, b: UInt64
        switch cleaned.count {
        case 6:
            (r, g, b) = ((int >> 16) & 0xFF, (int >> 8) & 0xFF, int & 0xFF)
        default:
            (r, g, b) = (100, 116, 139)
        }
        self.init(
            .sRGB,
            red: Double(r) / 255.0,
            green: Double(g) / 255.0,
            blue: Double(b) / 255.0,
            opacity: 1.0
        )
    }
}

public enum ThroneFormat {
    public static func bytes(_ count: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB, .useTB]
        formatter.countStyle = .binary
        return formatter.string(fromByteCount: max(0, count))
    }

    public static func speed(_ bytesPerSec: Int64) -> String {
        bytes(bytesPerSec) + "/s"
    }

    public static func duration(since timestamp: TimeInterval) -> String {
        guard timestamp > 0 else { return "00:00" }
        let elapsed = max(0, Int(Date().timeIntervalSince1970 - timestamp))
        let h = elapsed / 3600
        let m = (elapsed % 3600) / 60
        let s = elapsed % 60
        if h > 0 {
            return String(format: "%02d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }

    public static func latencyColor(_ latency: Int) -> Color {
        if latency <= 0 { return .red }
        if latency < 250 { return .green }
        if latency < 650 { return .orange }
        return .red
    }
}
