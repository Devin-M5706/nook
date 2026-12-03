import NookCore
import SwiftUI

/// Compact pill while Claude is the live activity: spark left of the notch; right of it,
/// tokens in the current 5-hour window when known, else how many sessions are working.
struct ClaudeCompactView: View {
    let model: IslandModel

    var body: some View {
        let m = model.metrics
        let ear = m.compactEar
        let claude = model.claude
        let window = claude.usage?.window.flatMap { $0.isActive(at: Date()) ? $0 : nil }
        HStack(spacing: 0) {
            PixelCritter(state: .typing, height: m.notch.height * 0.72)
                .frame(width: ear, height: m.notch.height)
                .offset(x: 4)
            Spacer(minLength: 0)
            Group {
                if let window {
                    Text(TokenFormat.tokens(window.tokens.total))
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundStyle(ClaudeStyle.clayLight)
                        .contentTransition(.numericText())
                } else if !claude.isActive, let today = claude.usage?.today, today.total > 0 {
                    // Idle with no current window: today's total, dimmer.
                    Text(TokenFormat.tokens(today.total))
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundStyle(ClaudeStyle.clayLight.opacity(0.7))
                } else if claude.isActive {
                    HStack(spacing: 2) {
                        Text("\(claude.busyCount)")
                            .font(.system(size: 12, weight: .bold).monospacedDigit())
                            .contentTransition(.numericText())
                        Image(systemName: "bolt.fill").font(.system(size: 7, weight: .bold))
                    }
                    .foregroundStyle(ClaudeStyle.clayLight)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(width: ear, height: m.notch.height)
            .offset(x: -4)
        }
        .frame(width: m.size(for: .compact).width, height: m.notch.height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Claude Code: \(claude.busyCount) working"
                            + (window.map { ", \(TokenFormat.tokens($0.tokens.total)) tokens this window" } ?? ""))
    }
}

/// "Session finished" toast: the spark winds down and pops, then "Done" + the title.
struct ClaudeToastView: View {
    let model: IslandModel
    let session: ClaudeSession

    var body: some View {
        let m = model.metrics
        let ear = m.toastEar
        HStack(spacing: 0) {
            PixelCritter(state: .done, height: m.notch.height * 0.72)
                .frame(width: ear, height: m.notch.height)
                .offset(x: 6)
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: -1) {
                Text("Done")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                Text(session.title)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(ClaudeStyle.clayLight.opacity(0.9))
                    .truncationMode(.tail)
            }
            .lineLimit(1)
            .frame(width: ear - 10, height: m.notch.height, alignment: .leading)
            .offset(x: -4)
        }
        .frame(width: m.size(for: .toast).width, height: m.notch.height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Claude Code finished: \(session.title)")
    }
}
