import Foundation

/// Checks a downloaded app's Info.plist before it replaces the running one.
public enum BundleCheck {
    /// nil when the bundle is the same app at the release's version; otherwise why not.
    /// - Parameters:
    ///   - info: the downloaded app's Info.plist.
    ///   - bundleID: the running app's identifier (`Bundle.main.bundleIdentifier`).
    ///   - version: the release being installed.
    public static func problem(info: [String: Any], bundleID: String?, version: SemVer) -> String? {
        guard let bundleID, info["CFBundleIdentifier"] as? String == bundleID else {
            return "The download isn't Nook (bundle identifier doesn't match)."
        }
        let shortVersion = info["CFBundleShortVersionString"] as? String
        guard let found = shortVersion.flatMap(SemVer.init), found == version else {
            return "The download's version (\(shortVersion ?? "none")) doesn't match v\(version)."
        }
        return nil
    }
}
