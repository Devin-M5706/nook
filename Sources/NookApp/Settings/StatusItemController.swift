import AppKit
import NookCore
import SwiftUI

/// Menu-bar icon, and the builder for Nook's menu. The same menu opens from a right-click
/// on the island (`makeMenu()`), because macOS hides status items behind the notch when
/// the menu bar is full, which can leave the island as the only way in.
@MainActor
final class StatusItemController: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let settings: SettingsStore
    private var settingsWindow: NSWindow?
    #if !APP_STORE
    /// Set by AppDelegate. Drives "Check for Updates…" and "Update to Nook vX…".
    var updater: UpdateController?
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
        menu.delegate = self
        populate(menu)
        item.menu = menu
    }

    /// A fresh copy of Nook's menu, for the island's right-click.
    func makeMenu() -> NSMenu {
        let menu = NSMenu()
        populate(menu)
        return menu
    }

    /// Rebuilt each time the status menu opens, so the update items match the status.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        populate(menu)
    }

    /// [Update to Nook vX…], Check for Updates…, Settings…, Nook on GitHub, Quit Nook.
    private func populate(_ menu: NSMenu) {
        #if !APP_STORE
        if let updater {
            for item in updateItems(for: updater.status) {
                item.target = self
                menu.addItem(item)
            }
            menu.addItem(.separator())
        }
        #endif
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        menu.addItem(.separator())
        let about = menu.addItem(withTitle: "Nook on GitHub", action: #selector(openGitHub), keyEquivalent: "")
        about.target = self
        menu.addItem(withTitle: "Quit Nook", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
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

extension StatusItemController {
    private func updateItems(for status: UpdateController.Status) -> [NSMenuItem] {
        let check = NSMenuItem(title: checkTitle(for: status), action: #selector(checkForUpdates), keyEquivalent: "")
        check.isEnabled = status != .checking && status != .installing
        guard case .available(let release) = status else { return [check] }
        let install = NSMenuItem(title: UpdatePill.menuTitle(release.version),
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
