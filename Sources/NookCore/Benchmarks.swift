import Foundation

/// Entry points for `nook-bench` (CI performance metrics). Thin wrappers over internal
/// types so the benchmark measures the same code the app runs.
public enum Benchmarks {
    public struct ScanResult: Sendable {
        public var seconds: Double
        public var bytes: Int
        public var lines: Int
        public var entries: Int
    }

    /// Scans `projects` the way ClaudeMonitor does: a cold full scan, then `rescan`
    /// (called after the caller appends lines) as an incremental scan.
    public final class UsageScan {
        private let scanner: UsageScanner
        public init(projects: URL) {
            scanner = UsageScanner(projectsDirectory: projects, retention: 30 * 86_400)
        }
        public func scan(now: Date = Date()) -> ScanResult {
            let s = scanner.scan(now: now).stats
            return ScanResult(seconds: s.duration, bytes: s.bytesRead, lines: s.linesParsed, entries: s.entries)
        }
        public var totalEntries: Int { scanner.entries.count }
    }
}
