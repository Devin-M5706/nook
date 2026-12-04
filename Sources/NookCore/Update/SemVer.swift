import Foundation

/// A release version like `0.4.57`. Parses `v0.4.57` or `0.4.57` (a missing patch or
/// minor reads as 0); anything else is nil. Ordered numerically, so 0.4.10 > 0.4.9.
public struct SemVer: Comparable, Hashable, Sendable, CustomStringConvertible {
    public var major: Int
    public var minor: Int
    public var patch: Int

    public init(major: Int, minor: Int, patch: Int) {
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    /// nil for anything that isn't 1–3 dot-separated non-negative integers, with an
    /// optional leading "v". Pre-release suffixes ("-beta") are rejected.
    public init?(_ string: String) {
        fatalError("TODO(updater agent)")
    }

    public var description: String { "\(major).\(minor).\(patch)" }

    public static func < (a: SemVer, b: SemVer) -> Bool {
        fatalError("TODO(updater agent)")
    }
}
