import Foundation

// STUB — owned by the Claude core agent. Keep the public API below; fill in the bodies.
// Internals (scanner, aggregator, session reader) go in their own files in this folder.

@MainActor
public final class ClaudeMonitor {
    public private(set) var snapshot: ClaudeSnapshot = .empty
    /// Fires on the main actor whenever `snapshot` changes.
    public var onChange: ((ClaudeSnapshot) -> Void)?
    /// Fires when a session goes from busy to idle (it finished and is waiting for you).
    public var onSessionFinished: ((ClaudeSession) -> Void)?

    /// `~/.claude`, or `$CLAUDE_CONFIG_DIR` when set.
    public nonisolated static var defaultRoot: URL {
        if let dir = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"], !dir.isEmpty {
            return URL(fileURLWithPath: dir, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude", isDirectory: true)
    }

    public init(root: URL = ClaudeMonitor.defaultRoot) {}

    public func start() {}
    public func stop() {}
    /// Force a re-read now.
    public func refresh() {}
}
