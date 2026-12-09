import NookCore
import SwiftUI

/// Compact pill while the assistant is busy (it takes over the Claude page's pill): a pulsing dot in the provider's
/// colour left of the notch, "Listening…" / "Thinking…" / "Answering…" right of it.
struct AssistantCompactView: View {
    let model: IslandModel

    var body: some View {
        let m = model.metrics
        let ear = m.compactEar(for: .assistant)
        let assistant = model.assistant
        let accent = AssistantStyle.accent(assistant.provider)
        let status = AssistantStyle.status(assistant.session.phase) ?? ""
        HStack(spacing: 0) {
            ProviderMascot(provider: assistant.provider, size: m.notch.height * 0.62, busy: true)
                .frame(width: ear, height: m.notch.height)
                .offset(x: 4)
            Spacer(minLength: 0)
            Text(status)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(accent)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(width: ear - 8, height: m.notch.height)
                .offset(x: -6)
                .contentTransition(.opacity)
                .animation(.easeOut(duration: 0.2), value: status)
        }
        .frame(width: m.size(for: .compact, layout: .assistant).width, height: m.notch.height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(assistant.provider.displayName): \(status)")
    }
}
