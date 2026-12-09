import Foundation

public enum UpdatePolicy {
    /// The release to offer, or nil: only a published (not draft, not prerelease)
    /// release with a Nook.zip asset whose version is strictly newer than `current`.
    public static func available(current: SemVer, latest: ReleaseInfo) -> ReleaseInfo? {
        guard latest.version > current, !latest.isDraft, !latest.isPrerelease,
              latest.zipURL != nil else { return nil }
        return latest
    }

    /// How often the app checks by itself. It also checks (if due) when the Mac wakes
    /// and when Settings opens. A day was too long: a one-time toast and a menu bar icon
    /// the notch can hide meant people went a whole release cycle without seeing one.
    public static let checkInterval: TimeInterval = 6 * 60 * 60

    /// Whether an automatic check is due, given the last one (nil: never checked).
    /// A last-check time in the future (clock changed) counts as due.
    public static func isCheckDue(lastCheck: Date?, now: Date) -> Bool {
        guard let lastCheck else { return true }
        let elapsed = now.timeIntervalSince(lastCheck)
        return elapsed < 0 || elapsed >= checkInterval
    }

    /// The first ~`limit` characters of the notes, cut at a word boundary, for alerts.
    public static func notesSnippet(_ notes: String, limit: Int = 600) -> String {
        let trimmed = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > limit else { return trimmed }
        let head = trimmed.prefix(limit)
        let cut = head.lastIndex(where: { $0.isWhitespace }) ?? head.endIndex
        return String(head[..<cut]) + "…"
    }
}
