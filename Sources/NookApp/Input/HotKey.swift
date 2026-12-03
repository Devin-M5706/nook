import Carbon.HIToolbox
import Foundation
import os

private let log = Logger(subsystem: "io.github.devin-m5706.nook", category: "hotkey")

/// A system-wide hotkey via Carbon's `RegisterEventHotKey`. Unlike a global
/// `NSEvent` key monitor, this needs no Accessibility or Input Monitoring permission,
/// and the keystroke is consumed (it doesn't also type into the frontmost app).
///
/// Create and use on the main thread. The handler runs on the main thread.
final class HotKey {
    /// ⌃⌥Space.
    static let defaultKeyCode = UInt32(kVK_Space)
    static let defaultModifiers = UInt32(controlKey | optionKey)
    static let defaultDisplay = "⌃⌥Space"

    let keyCode: UInt32
    let modifiers: UInt32
    private let handler: () -> Void
    private var ref: EventHotKeyRef?
    private let id: UInt32

    /// Registers the hotkey. Returns nil if the system refuses it (typically because
    /// another app already registered the same combination).
    ///
    /// - Parameters:
    ///   - keyCode: a virtual key code (`kVK_*`).
    ///   - modifiers: Carbon modifier mask (`controlKey | optionKey | cmdKey | shiftKey`).
    init?(keyCode: UInt32 = HotKey.defaultKeyCode, modifiers: UInt32 = HotKey.defaultModifiers,
          handler: @escaping () -> Void) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.handler = handler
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
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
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
            hotKey.handler()
            return noErr
        }, 1, &spec, nil, nil)
        guard status == noErr else {
            log.error("InstallEventHandler failed: \(status)")
            return false
        }
        handlerInstalled = true
        return true
    }
}
