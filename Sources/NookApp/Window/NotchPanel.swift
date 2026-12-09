import AppKit
import Observation
import SwiftUI
import NookCore

/// Owns the island's window: a transparent, non-activating panel pinned to the top
/// centre of the notched screen, click-through everywhere except the island itself.
@MainActor
final class NotchPanel {
    private let model: IslandModel
    private let panel: IslandPanel
    private let hosting: FirstMouseHostingView
    private var tracker: HoverTracker!

    private var screen: NSScreen
    private var isShown = false
    private var isFullscreenSuppressed = false
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var fullscreenRecheck: DispatchWorkItem?

    /// Intent delay before hovering the notch expands the island (seconds).
    var hoverDelay: TimeInterval {
        get { tracker.hoverDelay }
        set { tracker.hoverDelay = max(0, newValue) }
    }

    /// Grace period before the island collapses after the cursor leaves (seconds).
    var collapseDelay: TimeInterval {
        get { tracker.collapseDelay }
        set { tracker.collapseDelay = max(0, newValue) }
    }

    /// Two-finger horizontal trackpad swipes over the expanded island switch pages
    /// (left → next, right → previous). On by default.
    var swipeToSwitchPages: Bool {
        get { tracker.swipeEnabled }
        set { tracker.swipeEnabled = newValue }
    }

    /// The panel's window, for callers that need it (e.g. snapshots).
    var window: NSPanel { panel }

    /// Builds the island's right-click (or control-click) menu; nil shows none.
    var contextMenu: (() -> NSMenu?)?

    init(model: IslandModel) {
        self.model = model
        self.screen = Self.preferredScreen()

        let size = IslandMetrics.panelSize
        panel = IslandPanel(contentRect: CGRect(origin: .zero, size: size))
        hosting = FirstMouseHostingView(rootView: IslandView(model: model))
        hosting.sizingOptions = []
        hosting.frame = CGRect(origin: .zero, size: size)
        hosting.autoresizingMask = [.width, .height]
        panel.contentView = hosting
        panel.onContextClick = { [weak self] event in self?.showContextMenu(for: event) }

        tracker = HoverTracker(
            model: model,
            screenFrame: { [weak self] in self?.screen.frame ?? .zero },
            setAcceptsMouse: { [weak self] accepts in self?.panel.ignoresMouseEvents = !accepts }
        )
        // The assistant's text field needs keystrokes. The panel is non-activating, so
        // becoming key doesn't activate Nook or take the active app away from the user.
        model.assistant.onWantsKeyboard = { [weak self] in
            guard let self, !self.panel.isKeyWindow else { return }
            self.panel.makeKey()
        }
    }

    /// The screen with a notch if there is one, else the main screen.
    static func preferredScreen() -> NSScreen {
        NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main ?? NSScreen.screens[0]
    }

    func show() {
        guard !isShown else { return }
        isShown = true
        place()
        installObservers()
        observeModel()
        tracker.start()
        refreshFullscreen()
        applyVisibility()
    }

    func hide() {
        guard isShown else { return }
        isShown = false
        tracker.stop()
        for (center, token) in observers { center.removeObserver(token) }
        observers.removeAll()
        fullscreenRecheck?.cancel()
        fullscreenRecheck = nil
        panel.orderOut(nil)
    }

    // MARK: Placement

    private func place() {
        screen = Self.preferredScreen()
        model.setMetrics(IslandMetrics(screen: screen))
        let size = IslandMetrics.panelSize
        let frame = screen.frame
        let origin = CGPoint(x: (frame.midX - size.width / 2).rounded(),
                             y: frame.maxY - size.height)
        panel.setFrame(CGRect(origin: origin, size: size), display: true)
    }

    // MARK: Visibility

    private func applyVisibility(force: Bool = false) {
        guard isShown else { return }
        let visible = !isFullscreenSuppressed || model.state.musicVisible
        if visible {
            if force || !panel.isVisible { panel.orderFrontRegardless() }
            tracker.isSuspended = false
        } else {
            tracker.isSuspended = true
            if panel.isVisible { panel.orderOut(nil) }
        }
    }

    private func refreshFullscreen() {
        isFullscreenSuppressed = FullscreenDetector.isFullscreenApp(on: screen)
        applyVisibility()
    }

    /// Space switches animate; the window list settles a moment after the notification.
    private func refreshFullscreenSoon() {
        refreshFullscreen()
        fullscreenRecheck?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.refreshFullscreen() }
        }
        fullscreenRecheck = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    // MARK: Context menu

    /// The panel only takes the mouse while the cursor is over the island (HoverTracker),
    /// so a right-click there reaches the hosting view, which hands it here. The menu runs
    /// modally; `contextMenuOpen` keeps the island from collapsing while the cursor is on it.
    private func showContextMenu(for event: NSEvent) {
        guard let menu = contextMenu?() else { return }
        model.contextMenuOpen = true
        tracker.update()
        NSMenu.popUpContextMenu(menu, with: event, for: hosting)
        model.contextMenuOpen = false
        tracker.update()
    }

    // MARK: Keyboard

    /// Once the assistant (the Claude page's Gemini or Grok section) is no longer open,
    /// hand the keyboard back: typing must go to the app the user is in, not to a
    /// collapsed island. A non-activating panel can't resign key on its own (`resignKey`
    /// is a notification), so it's ordered out and straight back in, which lets the window
    /// server give key status back.
    private func releaseKeyIfDone() {
        guard panel.isKeyWindow, !(model.mode == .expanded && model.state.showsAssistant) else { return }
        panel.makeFirstResponder(nil)
        panel.orderOut(nil)
        if isShown { applyVisibility(force: true) }
    }

    // MARK: Observation

    private func installObservers() {
        let center = NotificationCenter.default
        let ws = NSWorkspace.shared.notificationCenter

        for (name, key) in [(NSWindow.didBecomeKeyNotification, true),
                            (NSWindow.didResignKeyNotification, false)] {
            observers.append((center, center.addObserver(forName: name, object: panel, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.model.assistant.setPanelKey(key) }
            }))
        }

        observers.append((center, center.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isShown else { return }
                self.place()
                self.refreshFullscreenSoon()
                self.tracker.update()
            }
        }))

        for name in [NSWorkspace.activeSpaceDidChangeNotification,
                     NSWorkspace.didActivateApplicationNotification] {
            observers.append((ws, ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.isShown else { return }
                    self.refreshFullscreenSoon()
                }
            }))
        }
    }

    /// Re-check visibility when music starts/stops and re-hit-test when the island
    /// changes shape under a still cursor (e.g. a toast appears).
    private func observeModel() {
        guard isShown else { return }
        withObservationTracking {
            _ = model.state
            _ = model.metrics
        } onChange: { [weak self] in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.isShown else { return }
                    self.applyVisibility()
                    self.releaseKeyIfDone()
                    self.tracker.update()
                    self.observeModel()
                }
            }
        }
    }
}

/// Borderless, non-activating, transparent, above the menu bar, on every Space.
final class IslandPanel: NSPanel {
    init(contentRect: CGRect) {
        super.init(contentRect: contentRect,
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered,
                   defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        // Set before `level`: assigning isFloatingPanel resets the level to .floating.
        isFloatingPanel = true
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 3)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isMovable = false
        isMovableByWindowBackground = false
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        isReleasedWhenClosed = false
        animationBehavior = .none
        ignoresMouseEvents = true
        acceptsMouseMovedEvents = true
    }

    /// Key only when a control truly needs it (becomesKeyOnlyIfNeeded); being a
    /// non-activating panel, even then the user's app stays active.
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Don't let AppKit push the window below the menu bar; it belongs over the notch.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }

    /// Right-clicks and control-clicks open Nook's menu. Caught here, at the window,
    /// because the hosting view never sees them: AppKit hands a click to the deepest view
    /// under the cursor, which is one of SwiftUI's own internal views, and those don't
    /// pass right-clicks up. Overriding rightMouseDown on the hosting view shipped in
    /// 0.4.8 and did nothing on a real Mac.
    var onContextClick: ((NSEvent) -> Void)?

    override func sendEvent(_ event: NSEvent) {
        if let onContextClick, Self.isContextClick(event) {
            onContextClick(event)
            return
        }
        super.sendEvent(event)
    }

    static func isContextClick(_ event: NSEvent) -> Bool {
        switch event.type {
        case .rightMouseDown: return true
        case .leftMouseDown: return event.modifierFlags.contains(.control)
        default: return false
        }
    }
}

/// Lets the first click on an inactive app's panel act on the control under it.
final class FirstMouseHostingView: NSHostingView<IslandView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
