import AppKit
import SwiftUI
import NookCore

// STUB — owned by the Window agent. Keep the API below (AppDelegate calls it).

@MainActor
final class NotchPanel {
    private let model: IslandModel

    init(model: IslandModel) {
        self.model = model
    }

    /// The screen with a notch if there is one, else the main screen.
    static func preferredScreen() -> NSScreen {
        NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main ?? NSScreen.screens[0]
    }

    func show() {}
    func hide() {}
}
