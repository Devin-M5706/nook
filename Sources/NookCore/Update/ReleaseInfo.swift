import Foundation

/// The parts of GitHub's `GET /repos/{owner}/{repo}/releases/latest` response Nook uses.
public struct ReleaseInfo: Equatable, Sendable {
    public var version: SemVer
    public var tag: String
    /// The release page, for "What's new" and as a fallback when installing fails.
    public var pageURL: URL
    /// `browser_download_url` of the `Nook.zip` asset; nil if the release has none.
    public var zipURL: URL?
    /// Release notes (markdown), possibly empty.
    public var notes: String
    public var isDraft: Bool
    public var isPrerelease: Bool

    public init(version: SemVer, tag: String, pageURL: URL, zipURL: URL?, notes: String = "",
                isDraft: Bool = false, isPrerelease: Bool = false) {
        self.version = version
        self.tag = tag
        self.pageURL = pageURL
        self.zipURL = zipURL
        self.notes = notes
        self.isDraft = isDraft
        self.isPrerelease = isPrerelease
    }

    /// The asset name install.sh and the updater download.
    public static let assetName = "Nook.zip"

    /// Parses the JSON body. nil if it isn't a release object or its tag isn't a version.
    public static func parse(json: Data) -> ReleaseInfo? {
        fatalError("TODO(updater agent)")
    }
}
