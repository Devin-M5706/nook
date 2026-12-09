import SwiftUI

/// "Update available" toast: a download symbol left of the notch, the version right of it.
/// Only shown by the direct-download build (the App Store build never sets the state).
struct UpdateToastView: View {
    let model: IslandModel
    /// "0.4.57"; empty shows "Update".
    let version: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var bounce = 0

    var body: some View {
        let m = model.metrics
        let ear = m.toastEar
        HStack(spacing: 0) {
            Image(systemName: "arrow.down.circle.fill")
                .font(.system(size: m.notch.height * 0.5, weight: .medium))
                .foregroundStyle(Self.tint)
                .symbolEffect(.bounce, options: .speed(1.2), value: bounce)
                .frame(width: ear, height: m.notch.height)
                .offset(x: 6)
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: -1) {
                Text("Update")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                if !version.isEmpty {
                    Text("v\(version)")
                        .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(Self.tint.opacity(0.9))
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(width: ear - 10, height: m.notch.height, alignment: .leading)
            .offset(x: -4)
        }
        .frame(width: m.size(for: .toast).width, height: m.notch.height)
        .onAppear { if !reduceMotion { bounce += 1 } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(version.isEmpty ? "Nook update available" : "Nook \(version) is available")
    }

    /// Shared with the expanded island's update pill.
    static let tint = Color(red: 0.25, green: 0.6, blue: 1.0)
}
