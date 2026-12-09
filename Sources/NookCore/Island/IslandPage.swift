import Foundation

/// The island's pages. Switched by tab dots, swipe, hotkey, or tapping the MacBook.
/// The voice assistant isn't a page of its own: it lives in the Claude page's Gemini and
/// Grok sections (see `ClaudePageSection`).
public enum IslandPage: String, CaseIterable, Equatable, Sendable {
    case music, claude, timer

    public var next: IslandPage {
        let all = Self.allCases
        return all[(all.firstIndex(of: self)! + 1) % all.count]
    }

    public var previous: IslandPage {
        let all = Self.allCases
        return all[(all.firstIndex(of: self)! + all.count - 1) % all.count]
    }
}
