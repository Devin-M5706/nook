import AppKit
import CoreGraphics

/// Best-effort: is the frontmost app fullscreen on a given screen?
///
/// There is no public API for "the active Space on display X is a fullscreen Space".
/// The heuristic uses the on-screen window list, which needs no Screen Recording
/// permission for bounds/owner/layer (only window *titles* are gated):
///
/// - the frontmost app owns a normal-layer window spanning the screen's full width and
///   at least its height minus the notch/menu-bar strip (fullscreen apps on a notched
///   screen sit below the notch by default), and
/// - no other app has a normal-layer window on that screen. A fullscreen Space shows
///   only its own app; a regular desktop almost always shows something else too.
///
/// Known false positive: a single zoomed window with the Dock hidden and no other app
/// windows on that screen. Known false negative: fullscreen split view (two apps).
enum FullscreenDetector {
    static func isFullscreenApp(on screen: NSScreen) -> Bool {
        guard let front = NSWorkspace.shared.frontmostApplication else { return false }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let frontPID = front.processIdentifier
        guard frontPID != ownPID,
              let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        else { return false }
        let display = CGDisplayBounds(CGDirectDisplayID(number.uint32Value))
        let topInset = max(screen.safeAreaInsets.top, NSStatusBar.system.thickness)

        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                    kCGNullWindowID) as? [[String: Any]]
        else { return false }

        var frontCovers = false
        for info in list {
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  pid != ownPID,
                  let dict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dict),
                  bounds.width > 1, bounds.height > 1
            else { continue }
            let onScreen = bounds.intersection(display)
            guard !onScreen.isNull, onScreen.width * onScreen.height > 100 else { continue }

            if pid == frontPID {
                if bounds.minX <= display.minX + 1, bounds.maxX >= display.maxX - 1,
                   bounds.minY <= display.minY + topInset + 1,
                   bounds.maxY >= display.maxY - 1,
                   bounds.height >= display.height - topInset - 1 {
                    frontCovers = true
                }
            } else {
                return false   // another app is visible on this screen: not a fullscreen Space
            }
        }
        return frontCovers
    }
}
