#if !APP_STORE
import Foundation
import NookCore

/// The file-system half of installing an update: download, unpack, verify, stage the
/// swap script. Runs off the main actor; UpdateController launches the script and quits.
enum UpdateInstaller {
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// What the running app is, so the download can be checked against it.
    struct Target: Sendable {
        let bundleID: String?
        let appURL: URL
        let pid: Int32
    }

    /// Returns the path of the swap script, ready to run with /bin/sh.
    static func prepare(release: ReleaseInfo, zipURL: URL, target: Target) async throws -> URL {
        try checkWritable(target.appURL)
        let work = FileManager.default.temporaryDirectory
            .appendingPathComponent("nook-update-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        do {
            let zip = try await download(zipURL, into: work)
            let app = try unpack(zip, into: work)
            try verify(app, release: release, bundleID: target.bundleID)
            let script = UpdateScript.make(pid: target.pid, source: app, destination: target.appURL, workDir: work)
            let scriptURL = work.appendingPathComponent("update.sh")
            try script.write(to: scriptURL, atomically: true, encoding: .utf8)
            return scriptURL
        } catch {
            try? FileManager.default.removeItem(at: work)
            throw error
        }
    }

    /// Starts the script detached from us: it outlives Nook, which quits right after.
    static func launch(script: URL) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = [script.path]
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
    }

    private static func checkWritable(_ app: URL) throws {
        let parent = app.deletingLastPathComponent().path
        guard FileManager.default.isWritableFile(atPath: parent) else {
            throw Failure(message: "Nook can't write to \(parent). Move Nook to your Applications folder, "
                          + "or download the update from the release page.")
        }
    }

    private static func download(_ url: URL, into work: URL) async throws -> URL {
        let dest = work.appendingPathComponent(ReleaseInfo.assetName)
        if url.isFileURL {
            try FileManager.default.copyItem(at: url, to: dest)
            return dest
        }
        var request = URLRequest(url: url, timeoutInterval: 120)
        request.setValue("Nook", forHTTPHeaderField: "User-Agent")
        let (temp, response) = try await URLSession(configuration: .ephemeral).download(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw Failure(message: "The download failed (HTTP \(http.statusCode)).")
        }
        try FileManager.default.moveItem(at: temp, to: dest)
        return dest
    }

    private static func unpack(_ zip: URL, into work: URL) throws -> URL {
        let out = work.appendingPathComponent("unpacked", isDirectory: true)
        try run("/usr/bin/ditto", ["-x", "-k", zip.path, out.path], failure: "The download couldn't be unpacked.")
        let direct = out.appendingPathComponent("Nook.app")
        if FileManager.default.fileExists(atPath: direct.path) { return direct }
        let children = (try? FileManager.default.contentsOfDirectory(at: out, includingPropertiesForKeys: nil)) ?? []
        for child in children {
            let nested = child.appendingPathComponent("Nook.app")
            if FileManager.default.fileExists(atPath: nested.path) { return nested }
        }
        throw Failure(message: "The download doesn't contain Nook.app.")
    }

    private static func verify(_ app: URL, release: ReleaseInfo, bundleID: String?) throws {
        let plist = app.appendingPathComponent("Contents/Info.plist")
        let info = NSDictionary(contentsOf: plist) as? [String: Any] ?? [:]
        if let problem = BundleCheck.problem(info: info, bundleID: bundleID, version: release.version) {
            throw Failure(message: problem)
        }
        try run("/usr/bin/codesign", ["--verify", "--deep", app.path],
                failure: "The downloaded app's code signature is invalid.")
    }

    private static func run(_ tool: String, _ args: [String], failure: String) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw Failure(message: failure) }
    }
}
#endif
