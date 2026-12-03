import NookCore
import SwiftUI

/// Page indicator under the notch band: the current page is a stretched white capsule,
/// the others small dots. The Claude dot glows clay while a session is working and you're
/// on another page, so you can see Claude is busy without switching. Click to switch.
struct PageDots: View {
    let model: IslandModel

    var body: some View {
        HStack(spacing: 0) {
            ForEach(IslandPage.allCases, id: \.self) { page in
                let selected = model.page == page
                Button { model.setPage(page) } label: {
                    Capsule()
                        .fill(color(page, selected: selected))
                        .frame(width: selected ? 16 : 5, height: 5)
                        .frame(width: (selected ? 16 : 5) + 9, height: 12)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleStyle())
                .help(Self.title(page))
                .accessibilityLabel("\(Self.title(page)) page")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    private func color(_ page: IslandPage, selected: Bool) -> Color {
        if selected { return .white.opacity(0.9) }
        if page == .claude && model.claude.isActive { return ClaudeStyle.clay }
        return .white.opacity(0.28)
    }

    static func title(_ page: IslandPage) -> String {
        switch page {
        case .music: return "Music"
        case .claude: return "Claude"
        case .timer: return "Timer"
        }
    }

    /// Which side a page lives on. The first page is to the left of every other page and
    /// the last to the right, so with two pages this gives exact slide directions.
    static func edge(for page: IslandPage) -> HorizontalEdge {
        page == IslandPage.allCases.first ? .leading : .trailing
    }
}

/// Horizontal slide + blur-fade between pages. Runs on whatever animation changed the
/// page (the model uses `IslandAnimation.morph`); Reduce Motion keeps only the fade.
struct PageSlideModifier: ViewModifier {
    let offset: CGFloat
    let active: Bool
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        content
            .offset(x: active && !reduceMotion ? offset : 0)
            .opacity(active ? 0 : 1)
            .blur(radius: active && !reduceMotion ? 6 : 0)
    }
}

extension AnyTransition {
    static func islandPage(edge: HorizontalEdge, reduceMotion: Bool) -> AnyTransition {
        let dx: CGFloat = edge == .leading ? -70 : 70
        return .modifier(active: PageSlideModifier(offset: dx, active: true, reduceMotion: reduceMotion),
                         identity: PageSlideModifier(offset: dx, active: false, reduceMotion: reduceMotion))
    }
}
