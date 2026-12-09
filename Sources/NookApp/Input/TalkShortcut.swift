import AppKit
import NookCore

/// The assistant's talk shortcut (⌘Space) versus Spotlight, which owns it by default.
@MainActor
enum TalkShortcut {
    static let spotlightMessage =
        "Spotlight is using ⌘Space. Turn off Spotlight's shortcut to talk to Nook with ⌘Space."

    /// Reads the system's shortcut settings fresh each time, so turning Spotlight's
    /// shortcut off in System Settings is seen without a relaunch.
    static var spotlightConflicts: Bool {
        let hotKeys = UserDefaults(suiteName: SpotlightShortcut.defaultsSuite)?
            .dictionary(forKey: SpotlightShortcut.defaultsKey)
        return SpotlightShortcut.conflicts(symbolicHotKeys: hotKeys)
    }

    /// System Settings > Keyboard (Keyboard Shortcuts… lives there), or the old pane.
    static func openKeyboardSettings() {
        let candidates = ["x-apple.systempreferences:com.apple.Keyboard-Settings.extension",
                          "x-apple.systempreferences:com.apple.preference.keyboard?Shortcuts"]
        for string in candidates {
            if let url = URL(string: string), NSWorkspace.shared.open(url) { return }
        }
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Library/PreferencePanes/Keyboard.prefPane"))
    }
}
