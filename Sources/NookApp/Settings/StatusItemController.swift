import AppKit
import NookCore
import SwiftUI

/// Menu-bar icon: the only visible way to reach settings or quit an LSUIElement app.
@MainActor
final class StatusItemController: NSObject {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let settings: SettingsStore
    private var settingsWindow: NSWindow?
    #if !APP_STORE
    /// Set by AppDelegate. Drives "Check for Updates…" and "Update to Nook vX…".
    var updater: UpdateController?
    /// Tags the update items so `menuNeedsUpdate` can replace them.
    private static let updateItemTag = 0x4E4F4F4B
    #endif

    init(settings: SettingsStore) {
        self.settings = settings
        super.init()
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "capsule.portrait.tophalf.filled",
                                   accessibilityDescription: "Nook")
                ?? NSImage(systemSymbolName: "music.note", accessibilityDescription: "Nook")
            button.image?.isTemplate = true
        }
        let menu = NSMenu()
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        #if !APP_STORE
        menu.delegate = self
        #endif
        menu.addItem(.separator())
        let about = menu.addItem(withTitle: "Nook on GitHub", action: #selector(openGitHub), keyEquivalent: "")
        about.target = self
        menu.addItem(withTitle: "Quit Nook", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
    }

    @objc func openSettings() {
        settings.onSettingsOpened?()
        if settingsWindow == nil {
            let host = NSHostingController(rootView: SettingsView(settings: settings))
            let window = NSWindow(contentViewController: host)
            window.title = "Nook Settings"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func openGitHub() {
        if let url = URL(string: "https://github.com/Devin-M5706/nook") {
            NSWorkspace.shared.open(url)
        }
    }
}

#if !APP_STORE
// MARK: Updates

extension StatusItemController: NSMenuDelegate {
    /// Rebuild the update items (right after Settings…) from the current status.
    func menuNeedsUpdate(_ menu: NSMenu) {
        for item in menu.items where item.tag == Self.updateItemTag {
            menu.removeItem(item)
        }
        guard let updater, let settingsIndex = menu.items.firstIndex(where: { $0.action == #selector(openSettings) })
        else { return }
        var index = settingsIndex + 1
        for item in updateItems(for: updater.status) {
            item.tag = Self.updateItemTag
            item.target = self
            menu.insertItem(item, at: index)
            index += 1
        }
    }

    private func updateItems(for status: UpdateController.Status) -> [NSMenuItem] {
        let check = NSMenuItem(title: checkTitle(for: status), action: #selector(checkForUpdates), keyEquivalent: "")
        check.isEnabled = status != .checking && status != .installing
        guard case .available(let release) = status else { return [check] }
        let install = NSMenuItem(title: "Update to Nook v\(release.version)…",
                                 action: #selector(installUpdate), keyEquivalent: "")
        install.attributedTitle = NSAttributedString(string: install.title, attributes: [
            .font: NSFont.menuFont(ofSize: 0).withWeight(.semibold),
        ])
        install.image = NSImage(systemSymbolName: "arrow.down.circle.fill", accessibilityDescription: nil)
        return [install, check]
    }

    private func checkTitle(for status: UpdateController.Status) -> String {
        switch status {
        case .checking: return "Checking for Updates…"
        case .installing: return "Installing Update…"
        default: return "Check for Updates…"
        }
    }

    @objc private func checkForUpdates() {
        guard let updater else { return }
        Task { @MainActor in
            let result = await updater.check(manual: true)
            showCheckResult(result, updater: updater)
        }
    }

    @objc private func installUpdate() {
        updater?.installUpdate()
    }

    private func showCheckResult(_ result: UpdateController.Status, updater: UpdateController) {
        let alert = NSAlert()
        switch result {
        case .available(let release):
            alert.messageText = "Nook v\(release.version) is available"
            alert.informativeText = whatsNew(release, current: updater.currentLabel)
            alert.addButton(withTitle: "Update")
            alert.addButton(withTitle: "Later")
        case .failed(let message):
            alert.alertStyle = .warning
            alert.messageText = "Couldn't check for updates"
            alert.informativeText = message
        case .installing:
            return
        default:
            alert.messageText = "You're up to date (\(updater.currentLabel))"
        }
        NSApp.activate(ignoringOtherApps: true)
        let response = alert.runModal()
        if case .available = result, response == .alertFirstButtonReturn {
            updater.installUpdate()
        }
    }

    private func whatsNew(_ release: ReleaseInfo, current: String) -> String {
        let intro = "You have \(current)."
        let notes = UpdatePolicy.notesSnippet(release.notes)
        guard !notes.isEmpty else { return intro }
        return intro + "\n\nWhat's new:\n" + notes
    }
}

private extension NSFont {
    func withWeight(_ weight: NSFont.Weight) -> NSFont {
        NSFont.systemFont(ofSize: pointSize, weight: weight)
    }
}
#endif
