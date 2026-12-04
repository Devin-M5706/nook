import Foundation

public enum UpdatePolicy {
    /// The release to offer, or nil: only a published (not draft, not prerelease)
    /// release with a Nook.zip asset whose version is strictly newer than `current`.
    public static func available(current: SemVer, latest: ReleaseInfo) -> ReleaseInfo? {
        fatalError("TODO(updater agent)")
    }

    /// How often the app checks by itself.
    public static let checkInterval: TimeInterval = 24 * 60 * 60
}
