import AppKit

/// App Store build only: the sandbox hides `~/.claude` until the user picks it once in an
/// Open panel. We keep a read-only security-scoped bookmark so access survives relaunches.
/// The direct-download build reads the folder directly and never uses this.
@MainActor
enum ClaudeFolderAccess {
    private static let key = "claudeFolderBookmark"

    /// The real home folder (inside the sandbox, NSHomeDirectory() is the container).
    static var realHome: URL {
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: dir), isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    static var isGranted: Bool { UserDefaults.standard.data(forKey: key) != nil }

    /// The granted folder, already opened for access; nil if never granted or gone.
    static func resolve() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope],
                                 relativeTo: nil, bookmarkDataIsStale: &stale) else {
            UserDefaults.standard.removeObject(forKey: key)
            return nil
        }
        _ = url.startAccessingSecurityScopedResource()
        if stale { save(url) }
        return url
    }

    /// Ask the user to pick their Claude folder. Returns it opened for access, or nil.
    static func choose() -> URL? {
        let panel = NSOpenPanel()
        panel.message = "Choose your Claude Code folder (.claude in your home folder) so Nook can show sessions and token usage. Nook only reads it."
        panel.prompt = "Allow"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.directoryURL = realHome.appendingPathComponent(".claude", isDirectory: true)
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        save(url)
        _ = url.startAccessingSecurityScopedResource()
        return url
    }

    private static func save(_ url: URL) {
        if let data = try? url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                                            includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}
