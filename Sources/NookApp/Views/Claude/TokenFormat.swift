import Foundation

/// Compact number and duration text for the Claude page. Unknown is always "—", never 0.
enum TokenFormat {
    /// 950 -> "950", 12_400 -> "12.4k", 840_000 -> "840k", 1_234_567 -> "1.2M".
    static func tokens(_ n: Int?) -> String {
        guard let n else { return "—" }
        guard n >= 1000 else { return "\(max(0, n))" }
        let units = ["k", "M", "B", "T"]
        var value = Double(n)
        for (i, unit) in units.enumerated() {
            value /= 1000
            // Round the way it will print, then promote if that rounds up to 1000.
            let text = value < 100 ? trimmed(String(format: "%.1f", value)) : String(format: "%.0f", value)
            if (Double(text) ?? value) < 1000 || i == units.count - 1 { return text + unit }
        }
        return "—"
    }

    /// "2h 14m", "42m", "3d 2h", "<1m".
    static func duration(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite else { return "—" }
        let s = Int(max(0, seconds))
        let d = s / 86_400, h = (s % 86_400) / 3600, m = (s % 3600) / 60
        if d > 0 { return h > 0 ? "\(d)d \(h)h" : "\(d)d" }
        if h > 0 { return m > 0 ? "\(h)h \(m)m" : "\(h)h" }
        if m > 0 { return "\(m)m" }
        return "<1m"
    }

    /// How long a session has been running, rounded down to the largest unit: "42m", "2h", "3d".
    static func uptime(since start: Date, now: Date = Date()) -> String {
        let s = Int(max(0, now.timeIntervalSince(start)))
        if s >= 86_400 { return "\(s / 86_400)d" }
        if s >= 3600 { return "\(s / 3600)h" }
        if s >= 60 { return "\(s / 60)m" }
        return "<1m"
    }

    private static func trimmed(_ s: String) -> String {
        s.hasSuffix(".0") ? String(s.dropLast(2)) : s
    }
}
