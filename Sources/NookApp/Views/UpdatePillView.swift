#if !APP_STORE
import NookCore
import SwiftUI

/// "Update to v0.4.7" in the expanded island's header row, beside the page dots, for as
/// long as an update is on offer. The toast shows once per version and the menu bar icon
/// can hide behind the notch, so this is the one place an update is always findable.
/// Clicking runs the status menu's install (`UpdateController.installOffer`).
struct UpdatePillView: View {
    let updater: UpdateController

    var body: some View {
        if let pill = updater.pill {
            HStack(spacing: 0) {
                Button { updater.installOffer() } label: { label(pill) }
                    .buttonStyle(PressScaleStyle())
                    .disabled(!pill.isActionable)
                    .help(pill.isActionable ? pill.accessibilityLabel : "Nook will relaunch when it's done")
                    .accessibilityLabel(pill.accessibilityLabel)
                if pill.isActionable {
                    Button { updater.dismissedVersion = pill.version } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 7, weight: .bold))
                            .foregroundStyle(.white.opacity(0.45))
                            .frame(width: 16, height: 18)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PressScaleStyle())
                    .help("Hide until Nook restarts")
                    .accessibilityLabel("Hide the update button")
                }
            }
            .padding(.trailing, pill.isActionable ? 0 : 7)
            .background(Capsule().fill(tint(pill).opacity(0.18)))
            .overlay(Capsule().strokeBorder(tint(pill).opacity(0.35), lineWidth: 0.5))
            .fixedSize()
            .transition(.opacity)
        }
    }

    private func label(_ pill: UpdatePill) -> some View {
        HStack(spacing: 4) {
            // A symbol rather than ProgressView: it pulses live and still renders offscreen.
            Image(systemName: symbol(pill))
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(tint(pill))
                .symbolEffect(.pulse, options: .repeating, isActive: !pill.isActionable)
            Text(pill.title)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white.opacity(0.92))
                .lineLimit(1)
        }
        .padding(.leading, 7)
        .frame(height: 18)
        .contentShape(Capsule())
    }

    private func symbol(_ pill: UpdatePill) -> String {
        if case .failed = pill { return "exclamationmark.circle.fill" }
        return "arrow.down.circle.fill"
    }

    private func tint(_ pill: UpdatePill) -> Color {
        if case .failed = pill { return Color(red: 1.0, green: 0.42, blue: 0.38) }
        return UpdateToastView.tint
    }
}
#endif
