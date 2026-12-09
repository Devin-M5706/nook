import Foundation

/// The island's pages. Switched by tab dots, swipe, hotkey, or tapping the MacBook.
public enum IslandPage: String, CaseIterable, Equatable, Sendable {
    case music, claude, timer, assistant

    /// Height of the expanded island below the notch band, in points. The assistant needs
    /// room for a conversation; every other page keeps the original height.
    public var expandedContentHeight: Double {
        self == .assistant ? 300 : 150
    }

    /// Extra width, in points, for each ear of this page's compact pill. The assistant's
    /// "Listening…" needs more room than a clock or a token count.
    public var compactEarExtra: Double {
        self == .assistant ? 26 : 0
    }

    public var next: IslandPage {
        let all = Self.allCases
        return all[(all.firstIndex(of: self)! + 1) % all.count]
    }

    public var previous: IslandPage {
        let all = Self.allCases
        return all[(all.firstIndex(of: self)! + all.count - 1) % all.count]
    }
}
