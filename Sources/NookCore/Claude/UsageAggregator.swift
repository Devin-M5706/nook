import Foundation

/// Pure aggregation of usage entries into what the island shows. No I/O, no clock: pass
/// `now` and a `Calendar` (tests pin both).
public enum UsageAggregator {
    public static let windowLength: TimeInterval = 5 * 3600
    public static let hourCount = 24

    public static func summarize(_ entries: [UsageEntry], now: Date, calendar: Calendar = .current) -> UsageSummary {
        let sorted = entries.sorted { $0.timestamp < $1.timestamp }

        // Today, since local midnight (Calendar handles DST days of 23 or 25 hours).
        let dayStart = calendar.startOfDay(for: now)
        var today = TokenCounts.zero
        var models: [String: TokenCounts] = [:]

        // 24 hourly buckets ending with the current local hour. Consecutive hour starts
        // are exactly 3600 s apart in absolute time (every zone's offset is a multiple of
        // 15 minutes and DST shifts by whole hours), so step in absolute time: on a
        // fall-back day the repeated 1 AM hour correctly gets two buckets.
        let currentHour = calendar.dateInterval(of: .hour, for: now)?.start ?? floorToHour(now)
        let firstHour = currentHour.addingTimeInterval(-3600 * Double(hourCount - 1))
        var hourly = (0..<hourCount).map { HourBucket(start: firstHour.addingTimeInterval(3600 * Double($0)), tokens: 0) }

        for e in sorted {
            if e.timestamp >= dayStart {
                today += e.tokens
                models[e.model, default: .zero] += e.tokens
            }
            let offset = e.timestamp.timeIntervalSince(firstHour)
            if offset >= 0 {
                let index = Int(offset / 3600)
                if index < hourCount { hourly[index].tokens += e.tokens.total }
            }
        }

        let byModel = models.map { ModelUsage(model: $0.key, tokens: $0.value) }
            .sorted { $0.tokens.total != $1.tokens.total ? $0.tokens.total > $1.tokens.total : $0.model < $1.model }

        return UsageSummary(today: today, window: activeWindow(sorted: sorted, now: now), hourly: hourly, byModel: byModel)
    }

    /// All 5-hour windows, ccusage-style. Walk entries in time order; a window starts at
    /// its first entry's time floored to the UTC hour (what ccusage does) and lasts 5 h. An
    /// entry at or after the window's end, or 5 h or more after the previous entry, opens
    /// a new window.
    static func windows(sorted: [UsageEntry]) -> [UsageWindow] {
        var out: [UsageWindow] = []
        var current: UsageWindow?
        var last = Date.distantPast
        for e in sorted {
            if var w = current, e.timestamp < w.end, e.timestamp.timeIntervalSince(last) < windowLength {
                w.tokens += e.tokens
                current = w
            } else {
                if let w = current { out.append(w) }
                let start = floorToHour(e.timestamp)
                current = UsageWindow(start: start, end: start.addingTimeInterval(windowLength), tokens: e.tokens)
            }
            last = e.timestamp
        }
        if let w = current { out.append(w) }
        return out
    }

    /// The window containing `now`, or nil.
    static func activeWindow(sorted: [UsageEntry], now: Date) -> UsageWindow? {
        windows(sorted: sorted).last { $0.isActive(at: now) }
    }

    static func floorToHour(_ date: Date) -> Date {
        Date(timeIntervalSince1970: (date.timeIntervalSince1970 / 3600).rounded(.down) * 3600)
    }

    /// The next moment the summary can change with no new data: the next hour (hourly
    /// buckets shift, midnight resets today) or the active window's end, whichever is
    /// first.
    public static func nextBoundary(after now: Date, summary: UsageSummary?, calendar: Calendar = .current) -> Date {
        let hourStart = calendar.dateInterval(of: .hour, for: now)?.start ?? floorToHour(now)
        var next = hourStart.addingTimeInterval(3600)
        let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? next
        next = min(next, midnight)
        if let end = summary?.window?.end, end > now { next = min(next, end) }
        return next
    }
}
