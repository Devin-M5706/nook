import NookCore
import SwiftUI

/// Page indicator under the notch band: the current page is a stretched white capsule,
/// the others small dots. The Claude dot glows clay while a session is working and the
/// Timer dot glows in the timer's colour while one is active, so you can see them without
/// switching. While the assistant listens or answers, the Claude dot glows in its
/// provider's colour instead (the assistant lives in the Claude page). Click to switch.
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
        if page == .claude && model.state.assistantActive {
            return AssistantStyle.accent(model.assistant.provider)
        }
        if page == .claude && model.claude.isActive { return ClaudeStyle.clay }
        if page == .timer && model.timer.isActive { return TimerStyle.accent(for: model.timer) }
        return .white.opacity(0.28)
    }

    static func title(_ page: IslandPage) -> String {
        switch page {
        case .music: return "Music"
        case .claude: return "Claude"
        case .timer: return "Timer"
        }
    }
}

/// Shows one page at a time and slides between them by direction of travel: going
/// forward the new page enters from the trailing side and the old one leaves to the
/// leading side; going back, mirrored.
///
/// SwiftUI removes a view with the transition it had when it was last rendered, so if
/// the direction and the page changed in the same update the outgoing page would leave
/// the old way. The switcher therefore renders the new direction first (old page still
/// showing) and swaps the page on the next turn of the run loop.
struct PageSwitcher<Key: Hashable, Content: View>: View {
    let key: Key
    /// The last switch went forward (`IslandModel.pageForward`).
    let forward: Bool
    @ViewBuilder let content: (Key) -> Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: Key?
    @State private var shownForward: Bool?

    var body: some View {
        let page = shown ?? key
        ZStack(alignment: .top) {
            content(page)
                .id(page)
                .transition(.islandPage(forward: shownForward ?? forward, reduceMotion: reduceMotion))
        }
        .onChange(of: key) { _, new in
            shownForward = forward
            DispatchQueue.main.async {
                withAnimation(IslandAnimation.morph) { shown = new }
            }
        }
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

    /// Forward: in from the trailing side, out to the leading side. Back: mirrored.
    static func islandPage(forward: Bool, reduceMotion: Bool) -> AnyTransition {
        .asymmetric(insertion: .islandPage(edge: forward ? .trailing : .leading, reduceMotion: reduceMotion),
                    removal: .islandPage(edge: forward ? .leading : .trailing, reduceMotion: reduceMotion))
    }
}
