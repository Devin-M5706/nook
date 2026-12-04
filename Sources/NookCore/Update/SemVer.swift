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
        var body = Substring(string)
        if body.first == "v" { body = body.dropFirst() }
        let parts = body.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count) else { return nil }
        var numbers: [Int] = []
        for part in parts {
            guard let n = Self.component(part) else { return nil }
            numbers.append(n)
        }
        while numbers.count < 3 { numbers.append(0) }
        self.init(major: numbers[0], minor: numbers[1], patch: numbers[2])
    }

    /// Digits only (no sign, no spaces), and small enough to fit an Int.
    private static func component(_ part: Substring) -> Int? {
        guard !part.isEmpty, part.count <= 9, part.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Int(part)
    }

    public var description: String { "\(major).\(minor).\(patch)" }

    public static func < (a: SemVer, b: SemVer) -> Bool {
        (a.major, a.minor, a.patch) < (b.major, b.minor, b.patch)
    }
}
