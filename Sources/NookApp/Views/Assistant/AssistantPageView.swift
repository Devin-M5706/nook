import NookCore
import SwiftUI

/// The expanded island's Assistant page: provider picker and status on top, the
/// conversation in the middle (scrolls, follows the newest text), then any error, then the
/// mic button and a one-line text field.
struct AssistantPageView: View {
    let model: IslandModel

    var body: some View {
        let assistant = model.assistant
        VStack(spacing: 8) {
            AssistantHeader(assistant: assistant)
            AssistantConversation(assistant: assistant)
                .frame(maxHeight: .infinity)
            if let problem = AssistantProblem(assistant: assistant) {
                AssistantProblemRow(problem: problem, openSettings: assistant.openSettings)
                    .transition(.opacity)
            }
            AssistantInputRow(assistant: assistant)
        }
        .padding(.top, 4)
        .frame(maxHeight: .infinity, alignment: .top)
        .animation(.easeOut(duration: 0.2), value: AssistantProblem(assistant: assistant)?.text)
        .onAppear { assistant.refreshConnectionIfNeeded() }
    }
}

// MARK: - Header

private struct AssistantHeader: View {
    let assistant: AssistantModel

    var body: some View {
        let accent = AssistantStyle.accent(assistant.provider)
        HStack(spacing: 8) {
            ProviderPicker(selected: assistant.provider, select: assistant.selectProvider)
            Spacer(minLength: 0)
            if let status = AssistantStyle.status(assistant.session.phase) {
                HStack(spacing: 5) {
                    PulsingDot(tint: accent, diameter: 5)
                    Text(status)
                }
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(accent.opacity(0.9))
                .transition(.opacity)
            } else {
                Text(assistant.talkHint)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.4))
                    .transition(.opacity)
            }
            if !assistant.session.history.isEmpty {
                IslandButton("arrow.counterclockwise", size: 10, diameter: 22, tint: .white.opacity(0.6),
                             help: "New conversation", action: assistant.clearConversation)
            }
        }
        .lineLimit(1)
        .animation(.easeOut(duration: 0.2), value: AssistantStyle.status(assistant.session.phase))
    }
}

/// Gemini · Grok as island capsules; the selection pill slides (same look as the Timer's).
private struct ProviderPicker: View {
    let selected: AssistantProvider
    let select: (AssistantProvider) -> Void

    @Namespace private var pill

    var body: some View {
        HStack(spacing: 0) {
            ForEach(AssistantProvider.allCases, id: \.self) { provider in
                let on = provider == selected
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { select(provider) }
                } label: {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(AssistantStyle.accent(provider))
                            .frame(width: 5, height: 5)
                            .opacity(on ? 1 : 0.45)
                        Text(provider.displayName)
                    }
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(on ? 0.95 : 0.5))
                    .padding(.horizontal, 9)
                    .frame(height: 20)
                    .background {
                        if on {
                            Capsule()
                                .fill(.white.opacity(0.16))
                                .matchedGeometryEffect(id: "pill", in: pill)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(PressScaleStyle())
                .accessibilityLabel(provider.displayName)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Capsule().fill(.white.opacity(0.07)))
    }
}

// MARK: - Conversation

private struct AssistantConversation: View {
    let assistant: AssistantModel

    @Environment(\.islandSnapshotMode) private var snapshotMode

    var body: some View {
        let session = assistant.session
        if session.history.isEmpty && !session.isBusy {
            AssistantEmptyState(assistant: assistant)
        } else if snapshotMode {
            // ImageRenderer can't draw an AppKit-backed ScrollView: show the newest lines,
            // bottom-aligned and clipped, which is what the live view scrolls to.
            Color.clear
                .overlay(alignment: .bottom) { messages.fixedSize(horizontal: false, vertical: true) }
                .clipped()
        } else {
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    messages
                }
                .scrollIndicators(.never)
                .onHover { assistant.transcriptHovered = $0 }
                .onDisappear { assistant.transcriptHovered = false }
                .onAppear { proxy.scrollTo(Self.bottomID, anchor: .bottom) }
                .onChange(of: scrollKey) { _, _ in
                    withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(Self.bottomID, anchor: .bottom) }
                }
            }
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0),
                                         .init(color: .black, location: 0.06),
                                         .init(color: .black, location: 1)],
                                 startPoint: .top, endPoint: .bottom))
        }
    }

    private static let bottomID = "assistant-bottom"

    /// Changes whenever new text lands, so the view follows it.
    private var scrollKey: String {
        let s = assistant.session
        var partial = 0
        if case .listening(let p) = s.phase { partial = p.count }
        return "\(s.history.count)-\(s.draft.count)-\(partial)-\(String(describing: s.phase).prefix(8))"
    }

    private var messages: some View {
        let session = assistant.session
        let accent = AssistantStyle.accent(assistant.provider)
        return VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(session.history.enumerated()), id: \.offset) { _, message in
                MessageRow(message: message, accent: accent)
            }
            switch session.phase {
            case .listening(let partial):
                UserBubble(text: partial.isEmpty ? "Listening…" : partial, live: true, accent: accent)
            case .thinking:
                ThinkingDots(tint: accent)
            case .answering:
                AnswerText(text: session.draft)
            case .idle, .failed:
                EmptyView()
            }
            Color.clear.frame(height: 1).id(Self.bottomID)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 6)
    }
}

private struct MessageRow: View {
    let message: ChatMessage
    let accent: Color

    var body: some View {
        switch message.role {
        case .user: UserBubble(text: message.text, live: false, accent: accent)
        case .assistant: AnswerText(text: message.text)
        }
    }
}

/// The question, right-aligned in a soft bubble. Live (still being heard) it's dimmer
/// with an accent edge.
private struct UserBubble: View {
    let text: String
    let live: Bool
    let accent: Color

    var body: some View {
        HStack {
            Spacer(minLength: 48)
            Text(text)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(live ? 0.7 : 0.88))
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(.white.opacity(live ? 0.06 : 0.11)))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(accent.opacity(live ? 0.55 : 0), lineWidth: 1))
        }
    }
}

private struct AnswerText: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(.white.opacity(0.95))
            .lineSpacing(2)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ThinkingDots: View {
    let tint: Color

    @Environment(\.islandSnapshotMode) private var snapshotMode
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let still = snapshotMode || reduceMotion
        TimelineView(.animation(minimumInterval: 1 / 20, paused: still)) { ctx in
            let t = still ? 0.4 : ctx.date.timeIntervalSinceReferenceDate
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { i in
                    let phase = (sin((t * 5) - Double(i) * 0.9) + 1) / 2
                    Circle()
                        .fill(tint)
                        .frame(width: 5, height: 5)
                        .opacity(0.35 + 0.65 * phase)
                        .offset(y: -2 * phase)
                }
            }
        }
        .frame(height: 14)
        .accessibilityLabel("Thinking")
    }
}

/// Nothing said yet: how to start, or how to connect.
private struct AssistantEmptyState: View {
    let assistant: AssistantModel

    var body: some View {
        let accent = AssistantStyle.accent(assistant.provider)
        let connected = assistant.isConnected != false
        VStack(spacing: 6) {
            ZStack {
                Circle().fill(accent.opacity(0.12))
                Image(systemName: connected ? "waveform" : "key.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(accent)
            }
            .frame(width: 42, height: 42)
            Text(connected ? "Ask \(assistant.provider.displayName) anything"
                           : "\(assistant.provider.displayName) isn't connected")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
            Text(!connected ? assistant.notConnectedMessage
                 : assistant.talkShortcutProblem
                    ?? (assistant.talkShortcutEnabled
                        ? "Hold \(HotKey.talkDisplay) and speak, click the mic, or type below."
                        : "Click the mic and speak, or type below."))
                .font(.system(size: 11.5))
                .foregroundStyle(.white.opacity(0.55))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if !connected {
                WhitePillButton(title: "Open Settings", action: assistant.openSettings)
                    .padding(.top, 4)
            } else if assistant.talkShortcutProblem != nil {
                WhitePillButton(title: "Open Keyboard Shortcuts…", action: TalkShortcut.openKeyboardSettings)
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Problems

/// An error from the provider or a notice about the microphone, shown above the input.
private struct AssistantProblem {
    let text: String
    let symbol: String
    let showsSettings: Bool

    @MainActor
    init?(assistant: AssistantModel) {
        if let notice = assistant.notice {
            text = notice
            symbol = "mic.slash.fill"
            showsSettings = false
        } else if case .failed(let error) = assistant.session.phase {
            text = error.userMessage
            symbol = "exclamationmark.triangle.fill"
            showsSettings = AssistantStyle.needsSettings(error)
        } else {
            return nil
        }
    }
}

private struct AssistantProblemRow: View {
    let problem: AssistantProblem
    let openSettings: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: problem.symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(AssistantStyle.warning)
            Text(problem.text)
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.85))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if problem.showsSettings {
                WhitePillButton(title: "Open Settings", action: openSettings, compact: true)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(AssistantStyle.warning.opacity(0.12)))
    }
}

private struct WhitePillButton: View {
    let title: String
    let action: () -> Void
    var compact = false

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: compact ? 10.5 : 12, weight: .semibold))
                .foregroundStyle(.black)
                .padding(.horizontal, compact ? 10 : 14)
                .padding(.vertical, compact ? 5 : 7)
                .background(Capsule().fill(.white.opacity(hovering ? 1 : 0.9)))
                .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle())
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hovering = h } }
        .fixedSize()
    }
}

// MARK: - Input

private struct AssistantInputRow: View {
    @Bindable var assistant: AssistantModel

    @FocusState private var focused: Bool
    @Environment(\.islandSnapshotMode) private var snapshotMode

    var body: some View {
        let accent = AssistantStyle.accent(assistant.provider)
        let phase = assistant.session.phase
        let busyNotListening = phase == .thinking || phase == .answering
        HStack(spacing: 8) {
            MicButton(listening: assistant.isListening, accent: accent, action: assistant.toggleMic)
            HStack(spacing: 6) {
                field
                if busyNotListening {
                    IslandButton("stop.fill", size: 9, diameter: 22, tint: .white.opacity(0.85),
                                 help: "Stop", action: assistant.cancel)
                } else if !assistant.typedText.trimmingCharacters(in: .whitespaces).isEmpty {
                    IslandButton("arrow.up", size: 10, diameter: 22, tint: .black, help: "Ask") { submit() }
                        .background(Circle().fill(accent))
                }
            }
            .padding(.leading, 12)
            .padding(.trailing, 4)
            .frame(height: 30)
            .background(Capsule().fill(.white.opacity(focused ? 0.12 : 0.08)))
            .overlay(Capsule().strokeBorder(accent.opacity(focused ? 0.5 : 0), lineWidth: 1))
            .animation(.easeOut(duration: 0.15), value: focused)
        }
        .onChange(of: focused) { _, on in assistant.setTyping(on) }
        .onDisappear { assistant.setTyping(false) }
    }

    @ViewBuilder
    private var field: some View {
        let prompt = "Ask \(assistant.provider.displayName)…"
        if snapshotMode {
            // ImageRenderer can't draw the AppKit-backed field; show its placeholder.
            Text(prompt)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.35))
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            TextField(prompt, text: $assistant.typedText)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(.white)
                .focused($focused)
                .onSubmit(submit)
                .onExitCommand { focused = false }
                .accessibilityLabel("Ask \(assistant.provider.displayName)")
        }
    }

    private func submit() {
        let text = assistant.typedText
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        assistant.typedText = ""
        assistant.ask(text: text)
    }
}

/// Click to start listening, click again to stop and ask. Rings pulse while it listens.
private struct MicButton: View {
    let listening: Bool
    let accent: Color
    let action: () -> Void

    @Environment(\.islandSnapshotMode) private var snapshotMode
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false
    @State private var pulse = false

    var body: some View {
        let animate = listening && !snapshotMode && !reduceMotion
        Button(action: action) {
            ZStack {
                if listening {
                    Circle()
                        .stroke(accent.opacity(0.6), lineWidth: 1.5)
                        .scaleEffect(animate && pulse ? 1.45 : 1.1)
                        .opacity(animate ? (pulse ? 0 : 0.9) : 0.5)
                }
                Circle()
                    .fill(listening ? accent : .white.opacity(hovering ? 0.18 : 0.11))
                Image(systemName: listening ? "waveform" : "mic.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(listening ? .black : .white)
                    .contentTransition(.symbolEffect(.replace))
            }
            .frame(width: 30, height: 30)
            .contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle())
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hovering = h } }
        .help(listening ? "Stop and ask" : "Talk (\(HotKey.talkDisplay))")
        .accessibilityLabel(listening ? "Stop listening and ask" : "Start listening")
        .onAppear { if animate { startPulse() } }
        .onChange(of: animate) { _, on in if on { startPulse() } else { pulse = false } }
    }

    private func startPulse() {
        pulse = false
        withAnimation(.easeOut(duration: 1.1).repeatForever(autoreverses: false)) { pulse = true }
    }
}
