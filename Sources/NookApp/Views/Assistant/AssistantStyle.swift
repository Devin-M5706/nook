import NookCore
import SwiftUI

/// Colours and copy shared by the assistant's page, pill and dot.
enum AssistantStyle {
    /// Gemini blue.
    static let gemini = Color(red: 0x6A / 255, green: 0x9B / 255, blue: 0xFF / 255)
    /// Grok: a cool near-white, the colour of its ball mascot.
    static let grok = Color(red: 0xD8 / 255, green: 0xE0 / 255, blue: 0xEA / 255)
    /// Errors and notices: warm, not alarm red.
    static let warning = Color(red: 0xFF / 255, green: 0xB0 / 255, blue: 0x6A / 255)

    static func accent(_ provider: AssistantProvider) -> Color {
        provider == .gemini ? gemini : grok
    }

    /// Short status for the pill and the page header; nil when idle.
    static func status(_ phase: AssistantSession.Phase) -> String? {
        switch phase {
        case .listening: return "Listening…"
        case .thinking: return "Thinking…"
        case .answering: return "Answering…"
        case .idle, .failed: return nil
        }
    }

    /// Errors that the user fixes in Settings (credentials), as opposed to transient ones.
    static func needsSettings(_ error: AssistantError) -> Bool {
        switch error {
        case .notConnected, .signInNotConfigured, .signInExpired: return true
        case .http(let status, _): return status == 401 || status == 403
        default: return false
        }
    }
}

/// A dot that breathes while `active`; still in snapshots and with Reduce Motion.
struct PulsingDot: View {
    let tint: Color
    var diameter: CGFloat = 8
    var active = true

    @Environment(\.islandSnapshotMode) private var snapshotMode
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    var body: some View {
        let animate = active && !snapshotMode && !reduceMotion
        Circle()
            .fill(tint)
            .frame(width: diameter, height: diameter)
            .background {
                Circle()
                    .fill(tint.opacity(0.45))
                    .scaleEffect(animate && pulse ? 2.3 : 1.4)
                    .opacity(Self.haloOpacity(animate: animate, pulse: pulse))
            }
            .shadow(color: tint.opacity(0.7), radius: 4)
            .onAppear { if animate { start() } }
            .onChange(of: animate) { _, on in if on { start() } else { pulse = false } }
    }

    private func start() {
        pulse = false
        withAnimation(.easeOut(duration: 1.1).repeatForever(autoreverses: false)) { pulse = true }
    }

    /// Halo fades out as it grows while animating; a steady faint halo when still.
    static func haloOpacity(animate: Bool, pulse: Bool) -> Double {
        guard animate else { return 0.5 }
        return pulse ? 0 : 0.8
    }
}
