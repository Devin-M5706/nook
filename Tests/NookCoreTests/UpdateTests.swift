import Foundation
import Testing
@testable import NookCore

private func v(_ s: String) -> SemVer { SemVer(s)! }

private func release(_ version: String, draft: Bool = false, prerelease: Bool = false,
                     zip: Bool = true) -> ReleaseInfo {
    ReleaseInfo(version: v(version), tag: "v\(version)",
                pageURL: URL(string: "https://github.com/Devin-M5706/nook/releases/tag/v\(version)")!,
                zipURL: zip ? URL(string: "https://example.com/Nook.zip") : nil,
                isDraft: draft, isPrerelease: prerelease)
}

private func json(_ object: [String: Any]) throws -> Data {
    try JSONSerialization.data(withJSONObject: object)
}

private let minimal: [String: Any] = [
    "tag_name": "v1.2.3",
    "html_url": "https://github.com/Devin-M5706/nook/releases/tag/v1.2.3",
]

@Suite struct SemVerTests {
    @Test func parsesWithAndWithoutPrefix() {
        #expect(SemVer("v0.4.57") == SemVer(major: 0, minor: 4, patch: 57))
        #expect(SemVer("0.4.57") == SemVer(major: 0, minor: 4, patch: 57))
    }

    @Test func missingComponentsReadAsZero() {
        #expect(SemVer("1.2") == SemVer(major: 1, minor: 2, patch: 0))
        #expect(SemVer("3") == SemVer(major: 3, minor: 0, patch: 0))
        #expect(SemVer("v3")?.description == "3.0.0")
    }

    @Test(arguments: ["", "v", "1.2.3.4", "1.x", "-1.0", "1.2.3-beta", " 1.2.3", "1.2.3 ", "1. 2",
                      "1..2", ".1", "1.", "V1.2", "vv1", "+1", "1.2.3\n", "１.２"])
    func rejectsMalformed(_ input: String) {
        #expect(SemVer(input) == nil)
    }

    @Test func ordersNumericallyNotLexically() {
        #expect(v("0.4.10") > v("0.4.9"))
        #expect(v("1.0.0") > v("0.99.99"))
        #expect(v("0.10.0") > v("0.9.99"))
        #expect(v("2.0.0") > v("1.99.99"))
    }

    @Test func equalVersionsAreNeitherLessNorGreater() {
        #expect(v("v1.2") == v("1.2.0"))
        #expect(!(v("1.2.0") < v("1.2")))
        #expect(!(v("1.2") < v("1.2.0")))
    }
}

@Suite struct ReleaseInfoTests {
    private func fixture() throws -> Data {
        let url = try #require(Bundle.module.url(forResource: "github-release", withExtension: "json",
                                                 subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    @Test func parsesARealisticRelease() throws {
        let info = try #require(ReleaseInfo.parse(json: fixture()))
        #expect(info.version == v("0.4.57"))
        #expect(info.tag == "v0.4.57")
        #expect(info.pageURL.absoluteString == "https://github.com/Devin-M5706/nook/releases/tag/v0.4.57")
        // Picks the asset named exactly Nook.zip, not the checksum listed before it.
        #expect(info.zipURL?.absoluteString
                == "https://github.com/Devin-M5706/nook/releases/download/v0.4.57/Nook.zip")
        #expect(info.notes.hasPrefix("## What's Changed"))
        #expect(!info.isDraft)
        #expect(!info.isPrerelease)
    }

    @Test func minimalReleaseHasDefaults() throws {
        let info = try #require(ReleaseInfo.parse(json: json(minimal)))
        #expect(info.notes == "")
        #expect(info.zipURL == nil)
        #expect(!info.isDraft && !info.isPrerelease)
    }

    @Test func nullBodyIsEmptyNotes() throws {
        var obj = minimal
        obj["body"] = NSNull()
        #expect(try ReleaseInfo.parse(json: json(obj))?.notes == "")
    }

    @Test func missingNookZipAssetMeansNoZipURL() throws {
        var obj = minimal
        obj["assets"] = [
            ["name": "Nook.zip.sha256", "browser_download_url": "https://example.com/Nook.zip.sha256"],
            ["name": "nook.zip", "browser_download_url": "https://example.com/nook.zip"],
            ["name": "Nook-0.4.57.zip", "browser_download_url": "https://example.com/Nook-0.4.57.zip"],
        ]
        let info = try #require(ReleaseInfo.parse(json: json(obj)))
        #expect(info.zipURL == nil)
    }

    @Test func readsDraftAndPrereleaseFlags() throws {
        var obj = minimal
        obj["draft"] = true
        obj["prerelease"] = true
        let info = try #require(ReleaseInfo.parse(json: json(obj)))
        #expect(info.isDraft)
        #expect(info.isPrerelease)
    }

    @Test func rejectsMissingTag() throws {
        var obj = minimal
        obj.removeValue(forKey: "tag_name")
        #expect(try ReleaseInfo.parse(json: json(obj)) == nil)
    }

    @Test func rejectsTagThatIsNotAVersion() throws {
        for tag in ["nightly", "v1.2.3-beta", ""] {
            var obj = minimal
            obj["tag_name"] = tag
            #expect(try ReleaseInfo.parse(json: json(obj)) == nil, "tag \(tag)")
        }
    }

    @Test func rejectsBadOrMissingPageURL() throws {
        for page in ["", "not a url", "javascript:alert(1)", "file:///etc/passwd"] {
            var obj = minimal
            obj["html_url"] = page
            #expect(try ReleaseInfo.parse(json: json(obj)) == nil, "html_url \(page)")
        }
        var obj = minimal
        obj.removeValue(forKey: "html_url")
        #expect(try ReleaseInfo.parse(json: json(obj)) == nil)
    }

    @Test func rejectsNonObjects() {
        #expect(ReleaseInfo.parse(json: Data("[]".utf8)) == nil)
        #expect(ReleaseInfo.parse(json: Data("not json".utf8)) == nil)
        #expect(ReleaseInfo.parse(json: Data(#"{"message":"Not Found"}"#.utf8)) == nil)
    }
}

@Suite struct UpdatePolicyTests {
    private let current = v("0.4.56")

    @Test func offersAStrictlyNewerPublishedReleaseWithAZip() {
        #expect(UpdatePolicy.available(current: current, latest: release("0.4.57")) == release("0.4.57"))
        #expect(UpdatePolicy.available(current: current, latest: release("1.0")) != nil)
    }

    @Test func neverOffersOlderOrEqual() {
        #expect(UpdatePolicy.available(current: current, latest: release("0.4.55")) == nil)
        #expect(UpdatePolicy.available(current: current, latest: release("0.4.56")) == nil)
    }

    @Test func neverOffersDraftsPrereleasesOrReleasesWithoutAZip() {
        #expect(UpdatePolicy.available(current: current, latest: release("0.4.57", draft: true)) == nil)
        #expect(UpdatePolicy.available(current: current, latest: release("0.4.57", prerelease: true)) == nil)
        #expect(UpdatePolicy.available(current: current, latest: release("0.4.57", zip: false)) == nil)
    }

    @Test func checkIsDueOncePerInterval() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        #expect(UpdatePolicy.isCheckDue(lastCheck: nil, now: now))
        #expect(!UpdatePolicy.isCheckDue(lastCheck: now.addingTimeInterval(-3600), now: now))
        #expect(UpdatePolicy.isCheckDue(lastCheck: now.addingTimeInterval(-UpdatePolicy.checkInterval), now: now))
        // A last check "in the future" means the clock moved back: don't wait a day.
        #expect(UpdatePolicy.isCheckDue(lastCheck: now.addingTimeInterval(3600), now: now))
    }

    @Test func checksEverySixHours() {
        #expect(UpdatePolicy.checkInterval == 6 * 60 * 60)
        let now = Date(timeIntervalSince1970: 1_000_000)
        #expect(!UpdatePolicy.isCheckDue(lastCheck: now.addingTimeInterval(-5 * 3600), now: now))
        #expect(UpdatePolicy.isCheckDue(lastCheck: now.addingTimeInterval(-6 * 3600), now: now))
    }

    @Test func notesSnippetCutsAtAWord() {
        #expect(UpdatePolicy.notesSnippet("  short  ") == "short")
        let long = String(repeating: "word ", count: 200)
        let snippet = UpdatePolicy.notesSnippet(long, limit: 22)
        #expect(snippet == "word word word word…")
    }
}

@Suite struct UpdateScriptTests {
    private let source = URL(fileURLWithPath: "/tmp/nook update 1/x/Nook.app")
    private let dest = URL(fileURLWithPath: "/Users/me/hack:proj/it's here/Nook.app")
    private let work = URL(fileURLWithPath: "/tmp/nook update 1")

    @Test func quotesForShell() {
        #expect(UpdateScript.quote("a b") == "'a b'")
        #expect(UpdateScript.quote("it's") == #"'it'\''s'"#)
        #expect(UpdateScript.quote("$(rm -rf ~)") == "'$(rm -rf ~)'")
    }

    @Test func everyPathIsQuoted() {
        let script = UpdateScript.make(pid: 4242, source: source, destination: dest, workDir: work)
        #expect(script.contains("'/tmp/nook update 1/x/Nook.app'"))
        #expect(script.contains(#"'/Users/me/hack:proj/it'\''s here/Nook.app'"#))
        #expect(script.contains(#"'/Users/me/hack:proj/it'\''s here/Nook.app.new'"#))
        #expect(script.contains("rm -rf '/tmp/nook update 1'"))
        #expect(!script.contains(" /tmp/nook update"))
    }

    @Test func stepsRunInOrder() throws {
        let script = UpdateScript.make(pid: 4242, source: source, destination: dest, workDir: work)
        #expect(script.hasPrefix("#!/bin/sh\n"))
        let steps = ["kill -0 4242", "/usr/bin/ditto", "mv '/Users", "com.apple.quarantine",
                     "/usr/bin/touch", "lsregister' -f", "/usr/bin/open '/Users", "rm -rf '/tmp/nook update 1'"]
        var cursor = script.startIndex
        for step in steps {
            let found = try #require(script.range(of: step, range: cursor..<script.endIndex), "missing \(step)")
            cursor = found.upperBound
        }
    }

    @Test func staysOnTheNewDirectoryUntilTheCopySucceeds() {
        let script = UpdateScript.make(pid: 1, source: source, destination: dest)
        let lines = script.split(separator: "\n")
        let ditto = lines.first { $0.hasPrefix("/usr/bin/ditto") }
        // The copy goes into the .new sibling, never straight into the destination.
        #expect(ditto?.contains("Nook.app.new'") == true)
        #expect(!script.contains("rm -rf '/tmp/nook update 1'"))
    }

    @Test func runsUnderSh() throws {
        let script = UpdateScript.make(pid: 1, source: source, destination: dest, workDir: work)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-n", "-c", script]
        try p.run()
        p.waitUntilExit()
        #expect(p.terminationStatus == 0)
    }
}

@Suite struct BundleCheckTests {
    private let id = "io.github.devin-m5706.nook"

    @Test func acceptsTheSameAppAtTheReleaseVersion() {
        let info: [String: Any] = ["CFBundleIdentifier": id, "CFBundleShortVersionString": "0.4.57"]
        #expect(BundleCheck.problem(info: info, bundleID: id, version: v("0.4.57")) == nil)
    }

    @Test func rejectsADifferentApp() {
        let info: [String: Any] = ["CFBundleIdentifier": "com.example.other", "CFBundleShortVersionString": "0.4.57"]
        #expect(BundleCheck.problem(info: info, bundleID: id, version: v("0.4.57")) != nil)
        #expect(BundleCheck.problem(info: [:], bundleID: id, version: v("0.4.57")) != nil)
    }

    @Test func rejectsWhenTheRunningAppHasNoIdentifier() {
        let info: [String: Any] = ["CFBundleIdentifier": id, "CFBundleShortVersionString": "0.4.57"]
        #expect(BundleCheck.problem(info: info, bundleID: nil, version: v("0.4.57")) != nil)
    }

    @Test func rejectsAVersionMismatch() {
        for found in ["0.4.56", "0.4.58", "dev", ""] {
            let info: [String: Any] = ["CFBundleIdentifier": id, "CFBundleShortVersionString": found]
            #expect(BundleCheck.problem(info: info, bundleID: id, version: v("0.4.57")) != nil, "\(found)")
        }
        let noVersion: [String: Any] = ["CFBundleIdentifier": id]
        #expect(BundleCheck.problem(info: noVersion, bundleID: id, version: v("0.4.57")) != nil)
    }
}

@Suite struct UpdatePillTests {
    @Test func hiddenWithoutAnOffer() {
        #expect(UpdatePill.resolve(offered: nil, installing: false, installFailed: false, dismissed: nil) == nil)
    }

    @Test func offersInstallsAndRetries() {
        let ver = v("0.4.7")
        #expect(UpdatePill.resolve(offered: ver, installing: false, installFailed: false, dismissed: nil) == .offer(ver))
        #expect(UpdatePill.resolve(offered: ver, installing: true, installFailed: false, dismissed: nil) == .installing(ver))
        #expect(UpdatePill.resolve(offered: ver, installing: false, installFailed: true, dismissed: nil) == .failed(ver))
    }

    @Test func dismissingHidesOnlyThatVersion() {
        #expect(UpdatePill.resolve(offered: v("0.4.7"), installing: false, installFailed: false,
                                   dismissed: v("0.4.7")) == nil)
        // A newer release than the one dismissed shows again.
        #expect(UpdatePill.resolve(offered: v("0.4.8"), installing: false, installFailed: false,
                                   dismissed: v("0.4.7")) == .offer(v("0.4.8")))
    }

    @Test func titlesMatchTheMenu() {
        #expect(UpdatePill.offer(v("0.4.7")).title == "Update to v0.4.7")
        #expect(UpdatePill.menuTitle(v("0.4.7")) == "Update to Nook v0.4.7…")
        #expect(UpdatePill.offer(v("0.4.7")).isActionable)
        #expect(UpdatePill.failed(v("0.4.7")).isActionable)
        #expect(!UpdatePill.installing(v("0.4.7")).isActionable)
    }
}
