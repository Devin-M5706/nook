import Carbon.HIToolbox
import Foundation
import os

private let log = Logger(subsystem: "io.github.devin-m5706.nook", category: "hotkey")

/// A system-wide hotkey via Carbon's `RegisterEventHotKey`. Unlike a global
/// `NSEvent` key monitor, this needs no Accessibility or Input Monitoring permission,
/// and the keystroke is consumed (it doesn't also type into the frontmost app).
///
/// Create and use on the main thread. Handlers run on the main thread. Every instance gets
/// its own hot key ID, so several combinations can be registered at once.
final class HotKey {
    /// ⌃⌥Space: switch page.
    static let defaultKeyCode = UInt32(kVK_Space)
    static let defaultModifiers = UInt32(controlKey | optionKey)
    static let defaultDisplay = "⌃⌥Space"

    /// ⌘Space: hold to talk to the assistant. Spotlight owns it by default; see
    /// `SpotlightShortcut`.
    static let talkKeyCode = UInt32(kVK_Space)
    static let talkModifiers = UInt32(cmdKey)
    static let talkDisplay = "⌘Space"

    let keyCode: UInt32
    let modifiers: UInt32
    private let onPress: () -> Void
    private let onRelease: (() -> Void)?
    private var ref: EventHotKeyRef?
    private let id: UInt32

    /// Registers the hotkey. Returns nil if the system refuses it (typically because
    /// another app already registered the same combination).
    ///
    /// - Parameters:
    ///   - keyCode: a virtual key code (`kVK_*`).
    ///   - modifiers: Carbon modifier mask (`controlKey | optionKey | cmdKey | shiftKey`).
    convenience init?(keyCode: UInt32 = HotKey.defaultKeyCode, modifiers: UInt32 = HotKey.defaultModifiers,
                      handler: @escaping () -> Void) {
        self.init(keyCode: keyCode, modifiers: modifiers, press: handler, release: nil)
    }

    /// Registers a hotkey that reports both halves of a keystroke, for push-to-talk:
    /// `onPress` when the combination goes down, `onRelease` when it comes up. Returns nil
    /// if the system refuses the combination.
    ///
    /// The release arrives when the main key comes up; letting go of a modifier first may
    /// not send it, so callers holding state open should also cap how long it stays open.
    convenience init?(keyCode: UInt32, modifiers: UInt32,
                      onPress: @escaping () -> Void, onRelease: @escaping () -> Void) {
        self.init(keyCode: keyCode, modifiers: modifiers, press: onPress, release: onRelease)
    }

    private init?(keyCode: UInt32, modifiers: UInt32, press: @escaping () -> Void, release: (() -> Void)?) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.onPress = press
        self.onRelease = release
        Self.nextID += 1
        self.id = Self.nextID

        guard Self.installHandlerIfNeeded() else { return nil }
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: Self.signature, id: id)
        let status = RegisterEventHotKey(keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else {
            log.error("RegisterEventHotKey failed: \(status)")
            return nil
        }
        self.ref = ref
        Self.registry[id] = Weak(self)
    }

    deinit { unregister() }

    func unregister() {
        guard let ref else { return }
        UnregisterEventHotKey(ref)
        self.ref = nil
        Self.registry[id] = nil
    }

    // MARK: Dispatch

    private struct Weak { weak var value: HotKey?; init(_ v: HotKey) { value = v } }

    /// 'NOOK'
    private static let signature: OSType = 0x4E4F_4F4B
    nonisolated(unsafe) private static var nextID: UInt32 = 0
    nonisolated(unsafe) private static var registry: [UInt32: Weak] = [:]
    nonisolated(unsafe) private static var handlerInstalled = false

    private static func installHandlerIfNeeded() -> Bool {
        guard !handlerInstalled else { return true }
        var specs = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            guard let event else { return OSStatus(eventNotHandledErr) }
            var hotKeyID = EventHotKeyID()
            let err = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                        EventParamType(typeEventHotKeyID), nil,
                                        MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            guard err == noErr, hotKeyID.signature == HotKey.signature,
                  let hotKey = HotKey.registry[hotKeyID.id]?.value else {
                return OSStatus(eventNotHandledErr)
            }
            switch GetEventKind(event) {
            case UInt32(kEventHotKeyPressed): hotKey.onPress()
            case UInt32(kEventHotKeyReleased): hotKey.onRelease?()   // press-only keys ignore it
            default: return OSStatus(eventNotHandledErr)
            }
            return noErr
        }, specs.count, &specs, nil, nil)
        guard status == noErr else {
            log.error("InstallEventHandler failed: \(status)")
            return false
        }
        handlerInstalled = true
        return true
    }
}
