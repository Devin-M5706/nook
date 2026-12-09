import Foundation
import Testing
@testable import NookCore

@Suite struct SpotlightShortcutTests {
    private func entry(enabled: Any?, key: Int = 49, mods: Int = 1_048_576) -> [String: Any] {
        var e: [String: Any] = ["value": ["parameters": [32, key, mods], "type": "standard"]]
        if let enabled { e["enabled"] = enabled }
        return e
    }

    @Test func unreadableOrMissingMeansTheDefaultIsOn() {
        #expect(SpotlightShortcut.conflicts(symbolicHotKeys: nil))
        #expect(SpotlightShortcut.conflicts(symbolicHotKeys: [:]))
        #expect(SpotlightShortcut.conflicts(symbolicHotKeys: ["65": entry(enabled: false)]))
    }

    @Test func enabledOnCommandSpaceConflicts() {
        #expect(SpotlightShortcut.conflicts(symbolicHotKeys: ["64": entry(enabled: true)]))
        #expect(SpotlightShortcut.conflicts(symbolicHotKeys: ["64": entry(enabled: NSNumber(value: 1))]))
        #expect(SpotlightShortcut.conflicts(symbolicHotKeys: ["64": entry(enabled: 1)]))
    }

    @Test func disabledDoesNotConflict() {
        #expect(!SpotlightShortcut.conflicts(symbolicHotKeys: ["64": entry(enabled: false)]))
        #expect(!SpotlightShortcut.conflicts(symbolicHotKeys: ["64": entry(enabled: NSNumber(value: 0))]))
        #expect(!SpotlightShortcut.conflicts(symbolicHotKeys: ["64": entry(enabled: 0)]))
    }

    @Test func reboundElsewhereDoesNotConflict() {
        // ⌥Space
        #expect(!SpotlightShortcut.conflicts(symbolicHotKeys: ["64": entry(enabled: true, mods: 524_288)]))
        // ⌘ + another key
        #expect(!SpotlightShortcut.conflicts(symbolicHotKeys: ["64": entry(enabled: true, key: 3)]))
    }

    @Test func entryWithoutEnabledOrParametersCountsAsOn() {
        #expect(SpotlightShortcut.conflicts(symbolicHotKeys: ["64": entry(enabled: nil)]))
        #expect(SpotlightShortcut.conflicts(symbolicHotKeys: ["64": ["enabled": true]]))
    }
}
