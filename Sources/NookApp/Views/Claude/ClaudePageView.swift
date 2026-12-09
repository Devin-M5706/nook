import NookCore
import SwiftUI

/// The expanded island's Claude page: a Claude · Gemini · Grok picker at the top right,
/// and under it the section it picks: Claude Code usage, or the voice assistant answering
/// with that provider. Sections slide like pages; the island's height follows them.
struct ClaudePageView: View {
    let model: IslandModel

    var body: some View {
        PageSwitcher(key: model.claudeSection, forward: model.sectionForward) { section in
            switch section {
            case .claude: ClaudeUsageView(model: model)
            case .gemini, .grok: AssistantPageView(model: model)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .topTrailing) {
            ClaudeSectionPicker(model: model)
                .padding(.top, 1)
        }
    }
}

/// The Claude section: sessions on the left, usage on the right, models along the bottom.
/// Reads only `model.claude`; every unknown value prints "—".
private struct ClaudeUsageView: View {
    let model: IslandModel

    var body: some View {
        let claude = model.claude
        if !claude.available {
            ClaudeEmptyView()
        } else {
            VStack(alignment: .leading, spacing: 0) {
                ClaudeHeader(claude: claude)
                    .padding(.trailing, ClaudeSectionPicker.reservedWidth)
                    .padding(.bottom, 6)
                HStack(alignment: .top, spacing: 14) {
                    SessionList(sessions: claude.sessions)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                    UsagePanel(usage: claude.usage)
                        .frame(width: 148)
                }
                Spacer(minLength: 5)
                ModelChips(usage: claude.usage)
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }
}

// MARK: - Header

private struct ClaudeHeader: View {
    let claude: ClaudeSnapshot

    var body: some View {
        let n = claude.sessions.count
        let busy = claude.busyCount
        HStack(spacing: 4) {
            PixelCritter(state: busy > 0 ? .typing : (n == 0 ? .sleeping : .idle), height: 26)
                .padding(.trailing, 2)
            if n == 0 {
                Text("No Claude Code sessions")
                    .foregroundStyle(.white.opacity(0.75))
            } else {
                Text("\(n) \(n == 1 ? "session" : "sessions")")
                    .foregroundStyle(.white)
                Text("·").foregroundStyle(.white.opacity(0.35))
                Text(busy > 0 ? "\(busy) working" : "all idle")
                    .foregroundStyle(busy > 0 ? ClaudeStyle.clayLight : .white.opacity(0.5))
                    .contentTransition(.numericText())
            }
        }
        .font(.system(size: 12.5, weight: .semibold))
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Sessions

private struct SessionList: View {
    let sessions: [ClaudeSession]
    static let maxShown = 3

    var body: some View {
        // Working sessions first; otherwise keep the monitor's order.
        let ordered = sessions.filter(\.isBusy) + sessions.filter { !$0.isBusy }
        let shown = ordered.prefix(Self.maxShown)
        VStack(alignment: .leading, spacing: 2) {
            if shown.isEmpty {
                Text("Run claude in a terminal and it shows up here.")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.45))
                    .lineLimit(2)
                    .padding(.top, 4)
            }
            ForEach(shown) { s in
                SessionRow(session: s)
            }
            if ordered.count > shown.count {
                Text("+\(ordered.count - shown.count) more")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.4))
                    .padding(.leading, 8)
            }
        }
    }
}

private struct SessionRow: View {
    let session: ClaudeSession

    private var title: some View {
        Text(session.title)
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(.white.opacity(session.isBusy ? 1 : 0.8))
    }

    var body: some View {
        let busy = session.isBusy
        HStack(spacing: 6) {
            // Title + project when both fit, else just the (truncated) title.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 5) {
                    title.fixedSize()
                    if session.name != nil, session.projectName != session.title {
                        Text(session.projectName)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.white.opacity(0.4))
                            .fixedSize()
                    }
                }
                title.truncationMode(.tail)
            }
            .lineLimit(1)
            .layoutPriority(1)
            Spacer(minLength: 4)
            HStack(spacing: 3) {
                if busy {
                    ClaudeSpark(active: true, size: 9)
                } else {
                    Circle().fill(.white.opacity(0.3)).frame(width: 4, height: 4)
                        .frame(width: 11.7, height: 11.7)
                }
                ClaudeStatusVerb(active: busy, seed: Int(session.pid), size: 10.5)
            }
            .fixedSize()
            Text(TokenFormat.uptime(since: session.startedAt))
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(.white.opacity(0.4))
                .frame(width: 24, alignment: .trailing)
        }
        .padding(.horizontal, 8)
        .frame(height: 20)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(busy ? ClaudeStyle.clay.opacity(0.13) : Color.white.opacity(0.05)))
        .help(session.name == nil ? session.cwd : "\(session.title) · \(session.cwd)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(session.title), \(busy ? "working" : "idle"), "
                            + "running \(TokenFormat.uptime(since: session.startedAt))")
    }
}

// MARK: - Usage

private struct UsagePanel: View {
    let usage: UsageSummary?

    var body: some View {
        let now = Date()
        let window = usage?.window.flatMap { $0.isActive(at: now) ? $0 : nil }
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 10) {
                UsageRing(window: window, now: now)
                    .frame(width: 46, height: 46)
                VStack(alignment: .leading, spacing: 1) {
                    Text("TODAY")
                        .font(.system(size: 8.5, weight: .semibold))
                        .kerning(0.6)
                        .foregroundStyle(.white.opacity(0.4))
                    Text(TokenFormat.tokens(usage?.today.total))
                        .font(.system(size: 15, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white)
                    Text(window.map { "resets in " + TokenFormat.duration($0.end.timeIntervalSince(now)) }
                         ?? "no 5h window")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.white.opacity(0.45))
                }
                .lineLimit(1)
            }
            HourlyChart(hourly: usage?.hourly ?? [])
                .frame(height: 20)
        }
    }
}

/// Fill = how far through the 5-hour window we are; centre = tokens used in it.
private struct UsageRing: View {
    let window: UsageWindow?
    let now: Date

    @Environment(\.islandSnapshotMode) private var snapshotMode
    @State private var shown: Double?

    var body: some View {
        let fraction = window.map { w in
            min(1, max(0, now.timeIntervalSince(w.start) / max(1, w.end.timeIntervalSince(w.start))))
        } ?? 0
        ZStack {
            Circle().stroke(.white.opacity(0.1), lineWidth: 4)
            Circle()
                .trim(from: 0, to: shown ?? (snapshotMode ? fraction : 0))
                .stroke(AngularGradient(colors: [ClaudeStyle.clay.opacity(0.75), ClaudeStyle.clayLight],
                                        center: .center, startAngle: .degrees(0),
                                        endAngle: .degrees(360 * max(fraction, 0.01))),
                        style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: -1) {
                Text(TokenFormat.tokens(window?.tokens.total))
                    .font(.system(size: 11.5, weight: .bold).monospacedDigit())
                    .foregroundStyle(window == nil ? .white.opacity(0.45) : .white)
                    // One line, shrinking to fit: without lineLimit, SwiftUI wraps instead of
                    // scaling, so totals of 10M and up broke into "39.8" over "M".
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)
                Text("5h")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.4))
            }
            .padding(.horizontal, 5)
        }
        .onAppear { withAnimation(.easeOut(duration: 0.7).delay(0.1)) { shown = fraction } }
        .onChange(of: fraction) { _, new in withAnimation(.easeOut(duration: 0.4)) { shown = new } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(window.map {
            "\(TokenFormat.tokens($0.tokens.total)) tokens this 5-hour window, resets in "
                + TokenFormat.duration($0.end.timeIntervalSince(now))
        } ?? "No active 5-hour window")
    }
}

/// 24 bars, oldest first; the current hour (last) in clay.
private struct HourlyChart: View {
    let hourly: [HourBucket]

    var body: some View {
        let bars = Array(hourly.suffix(24))
        let peak = max(1, bars.map(\.tokens).max() ?? 1)
        GeometryReader { geo in
            let count = 24
            let gap: CGFloat = 1.5
            let w = (geo.size.width - gap * CGFloat(count - 1)) / CGFloat(count)
            HStack(alignment: .bottom, spacing: gap) {
                ForEach(0..<count, id: \.self) { i in
                    // Left-pad with empty slots if the monitor gave fewer than 24.
                    let j = i - (count - bars.count)
                    let tokens = j >= 0 ? bars[j].tokens : 0
                    let current = j == bars.count - 1 && !bars.isEmpty
                    let h = tokens > 0 ? max(2.5, geo.size.height * CGFloat(tokens) / CGFloat(peak)) : 1.5
                    RoundedRectangle(cornerRadius: min(1.2, w / 2), style: .continuous)
                        .fill(current ? ClaudeStyle.clay
                              : .white.opacity(tokens > 0 ? 0.32 : 0.12))
                        .frame(width: w, height: h)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .bottomLeading)
        }
        .accessibilityHidden(true)
    }
}

private struct ModelChips: View {
    let usage: UsageSummary?

    var body: some View {
        HStack(spacing: 5) {
            if let models = usage?.byModel, !models.isEmpty {
                ForEach(models.prefix(3)) { m in
                    chip(m.displayName, TokenFormat.tokens(m.tokens.total))
                }
            } else {
                chip("Models", "—")
            }
            Spacer(minLength: 0)
        }
    }

    private func chip(_ name: String, _ value: String) -> some View {
        HStack(spacing: 4) {
            Text(name).foregroundStyle(.white.opacity(0.75))
            Text(value).foregroundStyle(.white.opacity(0.45)).monospacedDigit()
        }
        .font(.system(size: 10, weight: .medium))
        .lineLimit(1)
        .padding(.horizontal, 7)
        .frame(height: 17)
        .background(Capsule().fill(.white.opacity(0.07)))
    }
}

// MARK: - Not installed

private struct ClaudeEmptyView: View {
    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(LinearGradient(colors: [Color(white: 0.2), Color(white: 0.11)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                PixelCritter(state: .sleeping, height: 34)
            }
            .frame(width: 60, height: 60)
            VStack(alignment: .leading, spacing: 3) {
                Text("Claude Code not found")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                Text(Self.notFoundHint)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: .infinity)
    }

    #if APP_STORE
    static let notFoundHint = "Open Nook Settings → Claude Code → Choose folder… to show your sessions and usage here."
    #else
    static let notFoundHint = "Install Claude Code and its sessions and usage show up here."
    #endif
}
