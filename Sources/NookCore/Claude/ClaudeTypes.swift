import Foundation

/// Token counts as Claude Code records them in `message.usage`.
public struct TokenCounts: Equatable, Sendable {
    public var input: Int
    public var output: Int
    public var cacheCreation: Int
    public var cacheRead: Int

    public init(input: Int = 0, output: Int = 0, cacheCreation: Int = 0, cacheRead: Int = 0) {
        self.input = input
        self.output = output
        self.cacheCreation = cacheCreation
        self.cacheRead = cacheRead
    }

    public static let zero = TokenCounts()

    /// Everything, cache reads included (what ccusage calls total tokens).
    public var total: Int { input + output + cacheCreation + cacheRead }

    public static func + (a: TokenCounts, b: TokenCounts) -> TokenCounts {
        TokenCounts(input: a.input + b.input, output: a.output + b.output,
                    cacheCreation: a.cacheCreation + b.cacheCreation,
                    cacheRead: a.cacheRead + b.cacheRead)
    }

    public static func += (a: inout TokenCounts, b: TokenCounts) { a = a + b }
}

/// One deduplicated assistant response's usage. Content is never read or kept.
public struct UsageEntry: Equatable, Sendable {
    public var timestamp: Date
    public var model: String
    public var sessionId: String
    public var tokens: TokenCounts

    public init(timestamp: Date, model: String, sessionId: String, tokens: TokenCounts) {
        self.timestamp = timestamp
        self.model = model
        self.sessionId = sessionId
        self.tokens = tokens
    }
}

/// A 5-hour usage window, as Claude plans meter them.
public struct UsageWindow: Equatable, Sendable {
    public var start: Date
    public var end: Date
    public var tokens: TokenCounts

    public init(start: Date, end: Date, tokens: TokenCounts) {
        self.start = start
        self.end = end
        self.tokens = tokens
    }

    public func isActive(at date: Date) -> Bool { date >= start && date < end }
}

public struct HourBucket: Equatable, Sendable, Identifiable {
    public var start: Date
    public var tokens: Int
    public var id: Date { start }

    public init(start: Date, tokens: Int) {
        self.start = start
        self.tokens = tokens
    }
}

public struct ModelUsage: Equatable, Sendable, Identifiable {
    /// Raw id, e.g. "claude-opus-5-5".
    public var model: String
    public var tokens: TokenCounts
    public var id: String { model }

    public init(model: String, tokens: TokenCounts) {
        self.model = model
        self.tokens = tokens
    }

    /// "claude-opus-5-5" -> "Opus 5.5"; unknown shapes pass through.
    public var displayName: String {
        let parts = model.split(separator: "-").map(String.init)
        guard parts.count >= 2, parts[0] == "claude" else { return model }
        let family = parts[1].prefix(1).uppercased() + parts[1].dropFirst()
        let version = parts.dropFirst(2).prefix { $0.allSatisfy(\.isNumber) && $0.count <= 2 }
        return version.isEmpty ? family : "\(family) \(version.joined(separator: "."))"
    }
}

public struct UsageSummary: Equatable, Sendable {
    /// Since local midnight.
    public var today: TokenCounts
    /// The current 5-hour window; nil when no usage in the last 5 hours.
    public var window: UsageWindow?
    /// Exactly 24 buckets, oldest first, the last being the current hour.
    public var hourly: [HourBucket]
    /// Today's usage by model, largest first.
    public var byModel: [ModelUsage]

    public init(today: TokenCounts, window: UsageWindow?, hourly: [HourBucket], byModel: [ModelUsage]) {
        self.today = today
        self.window = window
        self.hourly = hourly
        self.byModel = byModel
    }

    public static let empty = UsageSummary(today: .zero, window: nil, hourly: [], byModel: [])
}

/// A running Claude Code session, from `~/.claude/sessions/<pid>.json`.
public struct ClaudeSession: Equatable, Sendable, Identifiable {
    public var pid: Int32
    public var sessionId: String
    /// The session's display name ("build-nook-notch-island"), or nil if unnamed.
    public var name: String?
    public var cwd: String
    public var isBusy: Bool
    public var startedAt: Date
    public var updatedAt: Date

    public var id: Int32 { pid }

    public init(pid: Int32, sessionId: String, name: String?, cwd: String, isBusy: Bool,
                startedAt: Date, updatedAt: Date) {
        self.pid = pid
        self.sessionId = sessionId
        self.name = name
        self.cwd = cwd
        self.isBusy = isBusy
        self.startedAt = startedAt
        self.updatedAt = updatedAt
    }

    /// Last path component of the working directory.
    public var projectName: String { (cwd as NSString).lastPathComponent }
    /// Name if set, else the project folder.
    public var title: String { name ?? projectName }
}

public struct ClaudeSnapshot: Equatable, Sendable {
    public var sessions: [ClaudeSession]
    /// nil until the first scan finishes (UI shows "—", never 0).
    public var usage: UsageSummary?
    /// false when `~/.claude` doesn't exist (Claude Code not installed).
    public var available: Bool

    public init(sessions: [ClaudeSession], usage: UsageSummary?, available: Bool) {
        self.sessions = sessions
        self.usage = usage
        self.available = available
    }

    public static let empty = ClaudeSnapshot(sessions: [], usage: nil, available: false)

    public var busyCount: Int { sessions.filter(\.isBusy).count }
    public var isActive: Bool { busyCount > 0 }
}
