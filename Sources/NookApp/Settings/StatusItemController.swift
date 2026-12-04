import AppKit
import SwiftUI

/// Menu-bar icon: the only visible way to reach settings or quit an LSUIElement app.
@MainActor
final class StatusItemController: NSObject {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let settings: SettingsStore
    private var settingsWindow: NSWindow?
    #if !APP_STORE
    /// Set by AppDelegate. TODO(updater agent): "Check for Updates…" / "Update to vX…" items.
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
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        menu.addItem(.separator())
        let about = menu.addItem(withTitle: "Nook on GitHub", action: #selector(openGitHub), keyEquivalent: "")
        about.target = self
        menu.addItem(withTitle: "Quit Nook", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
    }

    @objc func openSettings() {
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
