import Foundation

/// The update button in the expanded island: what it says, from the offered release and
/// what the updater is doing with it. Stays until Nook updates or it's dismissed.
public enum UpdatePill: Equatable, Sendable {
    /// An update is available; clicking installs it.
    case offer(SemVer)
    /// Downloading and swapping the app.
    case installing(SemVer)
    /// The install failed; clicking tries again.
    case failed(SemVer)

    /// nil hides the pill: nothing offered, or this version was dismissed this session.
    public static func resolve(offered: SemVer?, installing: Bool, installFailed: Bool,
                               dismissed: SemVer?) -> UpdatePill? {
        guard let offered, offered != dismissed else { return nil }
        if installing { return .installing(offered) }
        if installFailed { return .failed(offered) }
        return .offer(offered)
    }

    public var version: SemVer {
        switch self {
        case .offer(let v), .installing(let v), .failed(let v): return v
        }
    }

    public var title: String {
        switch self {
        case .offer(let v): return "Update to v\(v)"
        case .installing: return "Updating…"
        case .failed: return "Update failed · Retry"
        }
    }

    public var accessibilityLabel: String {
        switch self {
        case .offer(let v): return "Update Nook to version \(v)"
        case .installing(let v): return "Updating Nook to version \(v)"
        case .failed(let v): return "Updating to version \(v) failed. Try again"
        }
    }

    /// Clicking does something (installs or retries); not while installing.
    public var isActionable: Bool {
        if case .installing = self { return false }
        return true
    }

    /// The menu item that runs the same install: "Update to Nook v0.4.7…".
    public static func menuTitle(_ version: SemVer) -> String { "Update to Nook v\(version)…" }
}
