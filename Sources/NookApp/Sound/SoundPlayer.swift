import AppKit

/// Plays macOS system sounds (/System/Library/Sounds) by name. A copy of the named
/// sound is played so overlapping plays don't cut each other off.
@MainActor
enum SoundPlayer {
    /// System alert sounds offered in Settings.
    static let systemSounds = ["Basso", "Blow", "Bottle", "Frog", "Funk", "Glass", "Hero",
                               "Morse", "Ping", "Pop", "Purr", "Sosumi", "Submarine", "Tink"]

    /// Plays `name` once and returns the playing sound (keep it to stop it early).
    /// nil or "" plays nothing.
    @discardableResult
    static func play(_ name: String?) -> NSSound? {
        guard let name, !name.isEmpty,
              let sound = NSSound(named: NSSound.Name(name))?.copy() as? NSSound else { return nil }
        sound.play()
        return sound
    }
}
