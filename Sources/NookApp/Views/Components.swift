import AppKit
import SwiftUI

// MARK: - Content transition

/// Dynamic-Island content transition: blur + scale + fade. In after the shape has started
/// moving (`IslandAnimation.content`), out quickly so old content never lingers over a
/// shape that is already shrinking.
struct BlurScaleModifier: ViewModifier {
    let active: Bool
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        content
            .opacity(active ? 0 : 1)
            .blur(radius: active && !reduceMotion ? 8 : 0)
            .scaleEffect(active && !reduceMotion ? 0.86 : 1, anchor: .top)
    }
}

extension AnyTransition {
    static func islandContent(reduceMotion: Bool) -> AnyTransition {
        let insert = AnyTransition.modifier(
            active: BlurScaleModifier(active: true, reduceMotion: reduceMotion),
            identity: BlurScaleModifier(active: false, reduceMotion: reduceMotion))
            .animation(reduceMotion ? .easeInOut(duration: 0.2) : IslandAnimation.content)
        let remove = AnyTransition.modifier(
            active: BlurScaleModifier(active: true, reduceMotion: reduceMotion),
            identity: BlurScaleModifier(active: false, reduceMotion: reduceMotion))
            .animation(.easeOut(duration: reduceMotion ? 0.15 : 0.12))
        return .asymmetric(insertion: insert, removal: remove)
    }
}

// MARK: - Buttons

/// Press feedback: a quick shrink while held.
struct PressScaleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.86 : 1)
            .animation(.spring(response: 0.22, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

/// A round, borderless island control with a subtle circular hover highlight.
struct IslandButton<Label: View>: View {
    var diameter: CGFloat = 30
    var help: String
    let action: () -> Void
    @ViewBuilder var label: () -> Label

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            label()
                .frame(width: diameter, height: diameter)
                .background(Circle().fill(.white.opacity(hovering ? 0.13 : 0)))
                .contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle())
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hovering = h } }
        .help(help)
        .accessibilityLabel(help)
    }
}

extension IslandButton where Label == SymbolLabel {
    init(_ symbol: String, size: CGFloat = 13, diameter: CGFloat = 30, tint: Color = .white,
         help: String, action: @escaping () -> Void) {
        self.diameter = diameter
        self.help = help
        self.action = action
        self.label = { SymbolLabel(symbol: symbol, size: size, tint: tint) }
    }
}

struct SymbolLabel: View {
    let symbol: String
    let size: CGFloat
    let tint: Color

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(tint)
    }
}

// MARK: - Slider

/// iOS-style capsule slider. No stock `Slider`: the track thickens while hovered or
/// dragged, fills with the accent, and keeps showing the dragged value until the player
/// has caught up, so incoming snapshots never yank the thumb back mid-drag.
struct CapsuleSlider: View {
    /// The externally reported value, 0...1.
    let value: Double
    /// Owned by the parent so it can show the dragged value elsewhere (time labels).
    @Binding var override: Double?
    var tint: Color = .white
    var height: CGFloat = 14
    /// Called continuously while dragging (volume). Nil for seek-style sliders.
    var onChange: ((Double) -> Void)?
    /// Called once when the drag ends.
    var onCommit: (Double) -> Void

    @State private var hovering = false
    @State private var dragging = false
    @State private var releaseTask: Task<Void, Never>?

    var body: some View {
        GeometryReader { geo in
            let shown = min(max(override ?? value, 0), 1)
            let active = hovering || dragging
            let track: CGFloat = active ? 7 : 4.5
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.17))
                Capsule()
                    .fill(tint)
                    .frame(width: max(track, geo.size.width * shown))
            }
            .frame(height: track)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        releaseTask?.cancel()
                        if !dragging { withAnimation(.easeOut(duration: 0.15)) { dragging = true } }
                        let v = fraction(g.location.x, geo.size.width)
                        override = v
                        onChange?(v)
                    }
                    .onEnded { g in
                        let v = fraction(g.location.x, geo.size.width)
                        override = v
                        onCommit(v)
                        withAnimation(.easeOut(duration: 0.2)) { dragging = false }
                        // Hold the committed value briefly: the player reports back
                        // asynchronously, and the old value must not flash in between.
                        releaseTask = Task { @MainActor in
                            try? await Task.sleep(for: .seconds(1.2))
                            guard !Task.isCancelled else { return }
                            override = nil
                        }
                    }
            )
            .animation(.easeOut(duration: 0.15), value: active)
        }
        .frame(height: height)
        .onHover { h in hovering = h }
    }

    private func fraction(_ x: CGFloat, _ width: CGFloat) -> Double {
        guard width > 0 else { return 0 }
        return Double(min(max(x / width, 0), 1))
    }
}

// MARK: - Artwork

struct ArtworkView: View {
    let image: NSImage?
    let accent: Color
    let cornerRadius: CGFloat

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
            } else {
                LinearGradient(colors: [Color(white: 0.24), Color(white: 0.13)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "music.note")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.55))
                    .scaleEffect(1)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

// MARK: - Formatting

enum TimeText {
    static func format(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite else { return "—" }
        let s = max(0, Int(seconds.rounded(.down)))
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, sec) }
        return String(format: "%d:%02d", m, sec)
    }
}

// MARK: - Snapshot environment

private struct SnapshotModeKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// True when rendering offline with ImageRenderer: appear-animations start at their
    /// final state because nothing runs after the first frame.
    var islandSnapshotMode: Bool {
        get { self[SnapshotModeKey.self] }
        set { self[SnapshotModeKey.self] = newValue }
    }
}
