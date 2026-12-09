import Foundation

/// Whether Spotlight owns ⌘Space, which the assistant's talk shortcut wants. While it does,
/// Carbon's `RegisterEventHotKey` either fails or never fires for ⌘Space.
///
/// macOS keeps its own shortcuts in the `com.apple.symbolichotkeys` defaults domain under
/// `AppleSymbolicHotKeys`; entry 64 is "Show Spotlight search". A missing entry means the
/// shortcut has never been touched, so the system default (on, ⌘Space) applies.
public enum SpotlightShortcut {
    public static let defaultsSuite = "com.apple.symbolichotkeys"
    public static let defaultsKey = "AppleSymbolicHotKeys"
    /// "Show Spotlight search".
    public static let entryID = "64"

    /// Virtual key code for Space and the Cocoa modifier mask for Command, as stored in the
    /// entry's `value.parameters` (character, key code, modifiers).
    static let spaceKeyCode = 49
    static let commandMask = 1 << 20

    /// True if Spotlight's shortcut is on and bound to ⌘Space.
    ///
    /// - Parameter symbolicHotKeys: the `AppleSymbolicHotKeys` dictionary, nil if unreadable.
    public static func conflicts(symbolicHotKeys: [String: Any]?) -> Bool {
        guard let entry = symbolicHotKeys?[entryID] as? [String: Any] else { return true }
        guard boolValue(entry["enabled"]) ?? true else { return false }
        // Rebound to another key: ⌘Space is free even though Spotlight's shortcut is on.
        if let value = entry["value"] as? [String: Any],
           let params = value["parameters"] as? [Any], params.count >= 3,
           let key = intValue(params[1]), let mods = intValue(params[2]) {
            return key == spaceKeyCode && mods == commandMask
        }
        return true
    }

    private static func boolValue(_ any: Any?) -> Bool? {
        if let b = any as? Bool { return b }
        if let n = any as? NSNumber { return n.boolValue }
        if let i = any as? Int { return i != 0 }
        return nil
    }

    private static func intValue(_ any: Any) -> Int? {
        if let i = any as? Int { return i }
        if let n = any as? NSNumber { return n.intValue }
        return nil
    }
}
