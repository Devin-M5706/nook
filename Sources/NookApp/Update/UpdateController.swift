#if !APP_STORE
import AppKit
import NookCore
import Observation

/// Checks GitHub for a newer Nook and installs it in place. Every merge to main is
/// published as a release by CI, so "Update" brings in everything merged since.
/// Not in the App Store build (the store does its own updates).
@MainActor
@Observable
final class UpdateController {
    enum Status: Equatable {
        case idle
        case checking
        case upToDate
        case available(ReleaseInfo)
        case installing
        case failed(String)
    }

    private(set) var status: Status = .idle
    let current: SemVer?
    /// Check at launch and every `UpdatePolicy.checkInterval` (mirrors Settings).
    var autoCheck = true { didSet { scheduleAutoCheck() } }

    /// Called once per newly found version (IslandModel shows a toast).
    @ObservationIgnored var onUpdateFound: ((ReleaseInfo) -> Void)?

    @ObservationIgnored private let log = TraceLog(category: "update")
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var started = false
    @ObservationIgnored private var autoTask: Task<Void, Never>?
    @ObservationIgnored private var inFlight: Task<Status, Never>?

    private enum Key {
        static let lastCheck = "lastUpdateCheck"
        static let notified = "notifiedUpdateVersion"
    }

    static let releasesURL = URL(string: "https://api.github.com/repos/Devin-M5706/nook/releases/latest")!

    /// - Parameter currentVersion: CFBundleShortVersionString; nil or unparseable
    ///   (dev builds) means never offer an update.
    init(currentVersion: String?, defaults: UserDefaults = .standard) {
        self.current = currentVersion.flatMap(SemVer.init)
        self.defaults = defaults
    }

    /// "v0.4.57", or "a development build" when the version doesn't parse.
    var currentLabel: String { current.map { "v\($0)" } ?? "a development build" }

    /// Begin automatic checks (if `autoCheck`).
    func start() {
        started = true
        scheduleAutoCheck()
        #if DEBUG
        runSelfTestIfAsked()
        #endif
    }

    /// Check now (menu, Settings button).
    func checkNow() {
        Task { await check(manual: true) }
    }

    /// Runs a check (or joins the one in flight) and returns its result. Manual checks
    /// report failures; automatic ones fail silently.
    @discardableResult
    func check(manual: Bool) async -> Status {
        if let running = inFlight {
            let result = await running.value
            // A silent automatic failure shouldn't swallow the user's click.
            guard manual, result == .idle else { return result }
        }
        guard status != .installing else { return status }
        let task = Task { await self.performCheck(manual: manual) }
        inFlight = task
        let result = await task.value
        if inFlight == task { inFlight = nil }
        return result
    }

    /// Download, verify, swap the app and relaunch. Only when `status` is `.available`.
    func installUpdate() {
        guard case .available(let release) = status, let zipURL = release.zipURL else { return }
        status = .installing
        log.notice("installing update", ["version": .string(release.version.description)])
        let target = UpdateInstaller.Target(bundleID: Bundle.main.bundleIdentifier,
                                            appURL: Bundle.main.bundleURL,
                                            pid: ProcessInfo.processInfo.processIdentifier)
        Task {
            do {
                let script = try await Task.detached {
                    try await UpdateInstaller.prepare(release: release, zipURL: zipURL, target: target)
                }.value
                try UpdateInstaller.launch(script: script)
                NSApp.terminate(nil)
            } catch {
                installFailed(error, release: release)
            }
        }
    }

    // MARK: Checking

    private func performCheck(manual: Bool) async -> Status {
        let previous = status
        status = .checking
        let span = Trace.span("update.check", attributes: ["manual": .bool(manual)])
        do {
            let latest = try await fetchLatest()
            if !Self.feedOverridden { defaults.set(Date(), forKey: Key.lastCheck) }
            status = resolve(latest)
            span.end(["result": .string(resultName)])
        } catch {
            let message = Self.describe(error)
            span.end(error: message)
            log.error("update check failed", ["manual": .bool(manual)])
            status = manual ? .failed(message) : silentFallback(previous)
        }
        if case .available(let release) = status { notifyOnce(release) }
        return status
    }

    /// nil means the repo has no releases yet (404), which is "up to date".
    private func fetchLatest() async throws -> ReleaseInfo? {
        var request = URLRequest(url: Self.feedURL, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Nook", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession(configuration: .ephemeral).data(for: request)
        if let http = response as? HTTPURLResponse {
            if http.statusCode == 404 { return nil }
            guard (200..<300).contains(http.statusCode) else {
                throw UpdateInstaller.Failure(message: "GitHub answered HTTP \(http.statusCode).")
            }
        }
        guard let release = ReleaseInfo.parse(json: data) else {
            throw UpdateInstaller.Failure(message: "GitHub's answer didn't look like a release.")
        }
        return release
    }

    private func resolve(_ latest: ReleaseInfo?) -> Status {
        guard let latest, let current,
              let offer = UpdatePolicy.available(current: current, latest: latest) else { return .upToDate }
        return .available(offer)
    }

    private func silentFallback(_ previous: Status) -> Status {
        if case .available = previous { return previous }
        return .idle
    }

    private var resultName: String {
        if case .available = status { return "available" }
        return "up_to_date"
    }

    private func notifyOnce(_ release: ReleaseInfo) {
        let version = release.version.description
        guard defaults.string(forKey: Key.notified) != version else { return }
        defaults.set(version, forKey: Key.notified)
        onUpdateFound?(release)
    }

    // MARK: Automatic checks

    private func scheduleAutoCheck() {
        autoTask?.cancel()
        autoTask = nil
        guard started, autoCheck, Self.autoChecksAllowed else { return }
        autoTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let delay = await self?.checkIfDue() else { return }
                try? await Task.sleep(for: .seconds(delay))
            }
        }
    }

    /// Checks if a day has passed since the last check; returns seconds until the next.
    private func checkIfDue() async -> TimeInterval {
        let last = defaults.object(forKey: Key.lastCheck) as? Date
        let now = Date()
        guard Self.feedOverridden || UpdatePolicy.isCheckDue(lastCheck: last, now: now) else {
            let elapsed = now.timeIntervalSince(last ?? now)
            return max(60, UpdatePolicy.checkInterval - elapsed)
        }
        await check(manual: false)
        return UpdatePolicy.checkInterval
    }

    // MARK: Install failure

    private func installFailed(_ error: Error, release: ReleaseInfo) {
        let message = Self.describe(error)
        log.error("update install failed")
        status = .failed(message)
        #if DEBUG
        if selfTesting {
            print("update-selftest: install failed: \(message)")
            exit(1)
        }
        #endif
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Nook couldn't update"
        alert.informativeText = message
        alert.addButton(withTitle: "Open Release Page")
        alert.addButton(withTitle: "OK")
        if alert.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.open(release.pageURL)
        }
    }

    private static func describe(_ error: Error) -> String {
        if let failure = error as? UpdateInstaller.Failure { return failure.message }
        if let url = error as? URLError {
            return url.code == .timedOut ? "GitHub didn't answer in time." : "Couldn't reach GitHub."
        }
        return error.localizedDescription
    }

    // MARK: Feed and debug hooks

    /// `NOOK_UPDATE_FEED` (a URL, file:// allowed) replaces the GitHub API in DEBUG builds.
    private static var feedOverride: URL? {
        #if DEBUG
        return ProcessInfo.processInfo.environment["NOOK_UPDATE_FEED"].flatMap(URL.init(string:))
        #else
        return nil
        #endif
    }

    private static var feedOverridden: Bool { feedOverride != nil }
    private static var feedURL: URL { feedOverride ?? releasesURL }

    /// Debug builds don't check by themselves unless pointed at a test feed.
    private static var autoChecksAllowed: Bool {
        // A staging build (scripts/bundle-staging.sh) must never update itself into the
        // production app: it exists to test a branch before it reaches main.
        if Bundle.main.object(forInfoDictionaryKey: "NookStaging") as? Bool == true { return false }
        #if DEBUG
        return feedOverridden
        #else
        return true
        #endif
    }

    #if DEBUG
    @ObservationIgnored private var selfTesting = false

    /// `--update-selftest` (DEBUG only): check the feed and install whatever it offers,
    /// printing each step, with no menus or alerts. Used for end-to-end testing.
    private func runSelfTestIfAsked() {
        guard CommandLine.arguments.contains("--update-selftest") else { return }
        selfTesting = true
        Task {
            let result = await check(manual: true)
            print("update-selftest: current \(currentLabel), result \(result)")
            guard case .available = result else { exit(result == .upToDate ? 0 : 1) }
            installUpdate()
        }
    }
    #endif
}
#endif
