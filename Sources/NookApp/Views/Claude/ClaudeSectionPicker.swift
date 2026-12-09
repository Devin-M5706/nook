import NookCore
import SwiftUI

/// Claude · Gemini · Grok as island capsules at the top right of the Claude page; the
/// selection pill slides (same look as the Timer's mode picker). Drawn once by
/// `ClaudePageView` above the sections, so it stays put while they slide underneath.
struct ClaudeSectionPicker: View {
    let model: IslandModel

    /// Room the sections leave free at the trailing end of their header row.
    static let reservedWidth: CGFloat = 190
    static let height: CGFloat = 24

    @Namespace private var pill

    var body: some View {
        let selected = model.claudeSection
        HStack(spacing: 0) {
            ForEach(ClaudePageSection.allCases, id: \.self) { section in
                let on = section == selected
                Button {
                    model.setClaudeSection(section)
                } label: {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(Self.accent(section))
                            .frame(width: 5, height: 5)
                            .opacity(on ? 1 : 0.45)
                        Text(section.displayName)
                    }
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(on ? 0.95 : 0.5))
                    .padding(.horizontal, 9)
                    .frame(height: Self.height - 4)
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
                .accessibilityLabel(section.displayName)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Capsule().fill(.white.opacity(0.07)))
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Claude page section")
    }

    static func accent(_ section: ClaudePageSection) -> Color {
        section.provider.map(AssistantStyle.accent) ?? ClaudeStyle.clay
    }
}
