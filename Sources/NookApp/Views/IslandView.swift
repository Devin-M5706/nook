import SwiftUI
import NookCore

// STUB — owned by the UI agent. NotchPanel hosts `IslandView(model:)` in an
// NSHostingView the size of IslandMetrics.panelSize; draw the island top-centred.

struct IslandView: View {
    let model: IslandModel

    var body: some View {
        let size = model.metrics.size(for: model.mode)
        VStack(spacing: 0) {
            Rectangle()
                .fill(.black)
                .frame(width: size.width, height: size.height)
            Spacer(minLength: 0)
        }
        .frame(width: IslandMetrics.panelSize.width, height: IslandMetrics.panelSize.height)
    }
}
