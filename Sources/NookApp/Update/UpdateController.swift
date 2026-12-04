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

    /// - Parameter currentVersion: CFBundleShortVersionString; nil or unparseable
    ///   (dev builds) means never offer an update.
    init(currentVersion: String?) {
        self.current = currentVersion.flatMap(SemVer.init)
    }

    /// Begin automatic checks (if `autoCheck`).
    func start() {}

    /// Check now (menu, Settings button).
    func checkNow() {}

    /// Download, verify, swap the app and relaunch. Only when `status` is `.available`.
    func installUpdate() {}

    private func scheduleAutoCheck() {}
}
#endif
