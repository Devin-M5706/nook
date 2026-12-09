import AppKit
import NookCore
import os

private let log = Logger(subsystem: "io.github.devin-m5706.nook", category: "hover")

/// Watches the cursor and decides two things:
///
/// 1. Whether the panel should receive mouse events at all. The panel is much bigger
///    than the island, so it ignores the mouse everywhere except the island's current
///    rect; that keeps the menu bar and the apps underneath clickable.
/// 2. When to expand (hover with a short intent delay) and when to collapse (after a
///    grace period once the cursor has left the expanded island plus a margin).
///
/// Per-event work is a rect check and nothing else. Global mouse monitors need no
/// Accessibility permission. While the cursor is engaged with the island we also poll
/// the cursor position at 30 Hz, because a non-activating panel in an inactive app is
/// not guaranteed to see `mouseMoved` events itself, and the global monitor stops
/// seeing them once they are delivered to our window.
@MainActor
final class HoverTracker {
    /// Intent delay before a hover expands the island.
    var hoverDelay: TimeInterval = 0.1
    /// Grace period after the cursor leaves before the island collapses.
    var collapseDelay: TimeInterval = 0.3
    /// Extra slack around the expanded island before a leave counts.
    var collapseMargin: CGFloat = 12
    /// Two-finger horizontal swipes over the expanded island switch pages.
    var swipeEnabled = true

    /// When true (panel hidden), the tracker never expands and keeps the panel
    /// click-through.
    var isSuspended = false {
        didSet {
            guard isSuspended != oldValue else { return }
            if isSuspended {
                cancelExpand()
                cancelCollapse()
                dragging = false
                setAcceptsMouse(false)
                model.setHovering(false)
                stopPolling()
            } else {
                update()
            }
        }
    }

    private let model: IslandModel
    private let screenFrame: () -> CGRect
    private let applyAcceptsMouse: (Bool) -> Void

    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var scrollMonitor: Any?
    private var swipe = SwipeRecognizer()
    /// The current two-finger gesture began over the assistant's transcript (or while the
    /// assistant was busy): it scrolls, it doesn't switch pages.
    private var swipeSuppressed = false
    private var pollTimer: Timer?
    private var expandWork: DispatchWorkItem?
    private var collapseWork: DispatchWorkItem?
    private var acceptsMouse = false
    /// A press that began inside the island (e.g. a slider drag). While it lasts the
    /// island neither collapses nor turns click-through.
    private var dragging = false

    /// - Parameters:
    ///   - screenFrame: the frame of the screen the island is on (AppKit, y-up).
    ///   - setAcceptsMouse: flips the panel's `ignoresMouseEvents`.
    init(model: IslandModel,
         screenFrame: @escaping () -> CGRect,
         setAcceptsMouse: @escaping (Bool) -> Void) {
        self.model = model
        self.screenFrame = screenFrame
        self.applyAcceptsMouse = setAcceptsMouse
    }

    func start() {
        guard globalMonitor == nil else { return }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.mouseMoved, .leftMouseDragged]
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.mouseMoved, .leftMouseDragged, .leftMouseDown, .leftMouseUp]
        ) { [weak self] event in
            MainActor.assumeIsolated { self?.handleLocal(event.type) }
            return event
        }
        // Scroll events only reach this app while the cursor is over the island (the
        // panel is click-through everywhere else), so scrolling in other apps is
        // never seen, let alone affected.
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            MainActor.assumeIsolated { self?.handleScroll(event) }
            return event
        }
        update()
    }

    func stop() {
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        if let scrollMonitor { NSEvent.removeMonitor(scrollMonitor) }
        globalMonitor = nil
        localMonitor = nil
        scrollMonitor = nil
        stopPolling()
        cancelExpand()
        cancelCollapse()
        dragging = false
        setAcceptsMouse(false)
    }

    /// Re-evaluate against the current cursor position. Cheap; call it whenever the
    /// island's geometry may have changed (mode, metrics, screen).
    func update() {
        guard !isSuspended else { return }
        let p = NSEvent.mouseLocation

        if dragging, NSEvent.pressedMouseButtons & 1 == 0 {
            dragging = false   // missed the mouse-up
        }

        let rect = currentRect()
        let inside = Self.contains(rect, p)
        setAcceptsMouse(inside || dragging)

        if model.state.hovering {
            cancelExpand()
            if dragging || model.state.peeking || model.keepsOpen
                || Self.contains(rect.insetBy(dx: -collapseMargin, dy: -collapseMargin), p) {
                cancelCollapse()
            } else {
                scheduleCollapse()
            }
        } else {
            cancelCollapse()
            if inside { scheduleExpand() } else { cancelExpand() }
        }

        let engaged = inside || dragging || model.state.hovering
            || expandWork != nil || collapseWork != nil
        if engaged { startPolling() } else { stopPolling() }
    }

    // MARK: Private

    private func handleLocal(_ type: NSEvent.EventType) {
        switch type {
        case .leftMouseDown:
            if Self.contains(currentRect(), NSEvent.mouseLocation) { dragging = true }
        case .leftMouseUp:
            dragging = false
        default:
            break
        }
        update()
    }

    /// Trackpad swipe → page switch. Precise-delta gestures only (not mouse wheels),
    /// momentum ignored, one switch per gesture, only while expanded and under the cursor.
    private func handleScroll(_ event: NSEvent) {
        guard swipeEnabled, !isSuspended, event.hasPreciseScrollingDeltas,
              event.momentumPhase.isEmpty else { return }
        let phase: SwipeRecognizer.Phase
        if event.phase.contains(.began) || event.phase.contains(.mayBegin) {
            phase = .began
        } else if event.phase.contains(.changed) {
            phase = .changed
        } else if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
            phase = .ended
        } else {
            return
        }
        guard phase == .ended || (model.state.hovering && Self.contains(currentRect(), NSEvent.mouseLocation)) else {
            return
        }
        // In the Claude page's assistant sections a two-finger scroll over the conversation
        // is for reading it, and a page switch mid-answer would abandon the answer.
        if phase != .ended, model.state.showsAssistant,
           model.assistant.transcriptHovered || model.assistant.isActive {
            swipeSuppressed = true
        }
        if swipeSuppressed {
            if phase == .ended { swipeSuppressed = false }
            return
        }
        // Finger direction regardless of the natural-scrolling setting.
        let sign: CGFloat = event.isDirectionInvertedFromDevice ? 1 : -1
        let dx = Double(event.scrollingDeltaX * sign)
        let dy = Double(event.scrollingDeltaY * sign)
        switch swipe.handle(phase: phase, dx: dx, dy: dy) {
        case .left?: model.nextPage()
        case .right?: model.previousPage()
        case nil: break
        }
    }

    private func currentRect() -> CGRect {
        model.metrics.islandRect(for: model.mode, layout: model.state.layout, screenFrame: screenFrame())
    }

    /// Inclusive of the top edge: at the very top of the screen `mouseLocation.y` can
    /// equal `maxY`, which `CGRect.contains` would reject.
    private static func contains(_ rect: CGRect, _ p: CGPoint) -> Bool {
        p.x >= rect.minX && p.x <= rect.maxX && p.y >= rect.minY && p.y <= rect.maxY + 1
    }

    private func setAcceptsMouse(_ accepts: Bool) {
        guard accepts != acceptsMouse else { return }
        acceptsMouse = accepts
        log.debug("accepts mouse: \(accepts)")
        applyAcceptsMouse(accepts)
    }

    private func scheduleExpand() {
        guard expandWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.expandWork = nil
                if !self.isSuspended, Self.contains(self.currentRect(), NSEvent.mouseLocation) {
                    log.debug("expand")
                    self.model.setHovering(true)
                }
                self.update()
            }
        }
        expandWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, hoverDelay), execute: work)
    }

    private func cancelExpand() {
        expandWork?.cancel()
        expandWork = nil
    }

    private func scheduleCollapse() {
        guard collapseWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.collapseWork = nil
                let keep = self.currentRect().insetBy(dx: -self.collapseMargin, dy: -self.collapseMargin)
                if !self.dragging, !self.model.state.peeking, !self.model.keepsOpen,
                   !Self.contains(keep, NSEvent.mouseLocation) {
                    log.debug("collapse")
                    self.model.setHovering(false)
                }
                self.update()
            }
        }
        collapseWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, collapseDelay), execute: work)
    }

    private func cancelCollapse() {
        collapseWork?.cancel()
        collapseWork = nil
    }

    private func startPolling() {
        guard pollTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    private func stopPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
    }
}
