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
        guard let raw = try? JSONDecoder().decode(Raw.self, from: json),
              let version = SemVer(raw.tag),
              let page = webURL(raw.pageURL) else { return nil }
        let zip = raw.assets?.first { $0.name == assetName }.flatMap { assetURL($0.downloadURL) }
        return ReleaseInfo(version: version, tag: raw.tag, pageURL: page, zipURL: zip,
                           notes: raw.body ?? "", isDraft: raw.draft ?? false,
                           isPrerelease: raw.prerelease ?? false)
    }

    /// An absolute http(s) URL.
    private static func webURL(_ string: String?) -> URL? {
        guard let string, let url = URL(string: string),
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              url.host != nil else { return nil }
        return url
    }

    /// http(s), or file:// (a local test feed in debug builds).
    private static func assetURL(_ string: String?) -> URL? {
        guard let string, let url = URL(string: string) else { return nil }
        return url.isFileURL ? url : webURL(string)
    }

    private struct Raw: Decodable {
        struct Asset: Decodable {
            let name: String
            let downloadURL: String?
            enum CodingKeys: String, CodingKey {
                case name
                case downloadURL = "browser_download_url"
            }
        }
        let tag: String
        let pageURL: String?
        let body: String?
        let draft: Bool?
        let prerelease: Bool?
        let assets: [Asset]?
        enum CodingKeys: String, CodingKey {
            case tag = "tag_name"
            case pageURL = "html_url"
            case body, draft, prerelease, assets
        }
    }
}
