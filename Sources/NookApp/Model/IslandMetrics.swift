import AppKit
import NookCore

/// Geometry shared by the panel (hit-testing, placement) and the views (shape size).
/// One source of truth so the clickable area always matches what's drawn.
struct IslandMetrics: Equatable {
    /// The hardware notch in points. Screens without a notch get a virtual one.
    var notch: CGSize
    var hasNotch: Bool

    /// The panel is a fixed transparent canvas, top-centred on the screen. The island
    /// is drawn top-centred inside it and only its current rect receives clicks. Tall
    /// enough for the tallest layout (the Claude page's assistant sections) under the tallest notch.
    static let panelSize = CGSize(width: 760, height: 380)

    static let virtualNotch = CGSize(width: 190, height: 32)

    init(notch: CGSize, hasNotch: Bool) {
        self.notch = notch
        self.hasNotch = hasNotch
    }

    init(screen: NSScreen) {
        let top = screen.safeAreaInsets.top
        if top > 0,
           let left = screen.auxiliaryTopLeftArea,
           let right = screen.auxiliaryTopRightArea {
            let width = screen.frame.width - left.width - right.width
            self.init(notch: CGSize(width: width, height: top), hasNotch: true)
        } else {
            self.init(notch: Self.virtualNotch, hasNotch: false)
        }
    }

    /// Width of each "ear" that sticks out beside the notch in compact mode.
    var compactEar: CGFloat { notch.height + 14 }
    func compactEar(for layout: IslandLayout) -> CGFloat { compactEar + CGFloat(layout.compactEarExtra) }
    var toastEar: CGFloat { 76 }

    /// - Parameter layout: `IslandState.layout`. The assistant's pill is wider and its
    ///   expanded sections taller; every other page and section is the original size.
    func size(for mode: IslandMode, layout: IslandLayout = .standard) -> CGSize {
        switch mode {
        case .idle:
            return notch
        case .compact:
            return CGSize(width: notch.width + compactEar(for: layout) * 2, height: notch.height)
        case .toast:
            return CGSize(width: notch.width + toastEar * 2, height: notch.height)
        case .expanded:
            return CGSize(width: max(notch.width + 230, 450),
                          height: notch.height + CGFloat(layout.expandedContentHeight))
        }
    }

    /// Corner radius of the island's bottom corners for a mode.
    func bottomRadius(for mode: IslandMode) -> CGFloat {
        switch mode {
        case .idle: return 10
        case .compact, .toast: return notch.height / 2
        case .expanded: return 32
        }
    }

    /// The island's rect in screen coordinates for a given screen frame (AppKit, y-up).
    func islandRect(for mode: IslandMode, layout: IslandLayout = .standard, screenFrame: CGRect) -> CGRect {
        let s = size(for: mode, layout: layout)
        return CGRect(x: screenFrame.midX - s.width / 2,
                      y: screenFrame.maxY - s.height,
                      width: s.width, height: s.height)
    }
}
