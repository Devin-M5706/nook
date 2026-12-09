import Foundation

/// The Claude page's sections, picked by a segmented control at the top of the page:
/// Claude Code usage, or the voice assistant answering with Gemini or Grok. The assistant
/// sections *are* the provider choice: picking one picks the provider.
public enum ClaudePageSection: String, CaseIterable, Equatable, Sendable {
    case claude, gemini, grok

    /// The assistant provider this section talks to; nil for the Claude Code section.
    public var provider: AssistantProvider? {
        switch self {
        case .claude: return nil
        case .gemini: return .gemini
        case .grok: return .grok
        }
    }

    public init(provider: AssistantProvider) {
        switch provider {
        case .gemini: self = .gemini
        case .grok: self = .grok
        }
    }

    /// Shows the assistant rather than Claude Code usage.
    public var isAssistant: Bool { provider != nil }

    public var displayName: String {
        provider?.displayName ?? "Claude"
    }
}

/// The two size knobs the island has besides its mode: how tall the expanded island is
/// below the notch band, and how much wider than usual each ear of the compact pill is.
public struct IslandLayout: Equatable, Sendable {
    public var expandedContentHeight: Double
    public var compactEarExtra: Double

    public init(expandedContentHeight: Double, compactEarExtra: Double) {
        self.expandedContentHeight = expandedContentHeight
        self.compactEarExtra = compactEarExtra
    }

    /// Every page and section except the assistant: the original island.
    public static let standard = IslandLayout(expandedContentHeight: 150, compactEarExtra: 0)
    /// The assistant needs room for a conversation, and its pill's "Listening…" needs
    /// more room than a clock or a token count.
    public static let assistant = IslandLayout(expandedContentHeight: 300, compactEarExtra: 26)
}
