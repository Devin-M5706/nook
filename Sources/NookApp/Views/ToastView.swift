import NookCore
import SwiftUI

/// Device connect / disconnect: device symbol left of the notch, battery right of it.
struct ToastView: View {
    let model: IslandModel
    let event: DeviceEvent

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var bounce = 0

    var body: some View {
        let m = model.metrics
        let ear = m.toastEar
        let connected = event.isConnect
        let headline = event.device.battery?.headline
        HStack(spacing: 0) {
            Image(systemName: event.device.kind.symbolName)
                .font(.system(size: m.notch.height * 0.5, weight: .medium))
                .foregroundStyle(connected ? Color.white : Color.white.opacity(0.45))
                .symbolEffect(.bounce, options: .speed(1.2), value: bounce)
                .frame(width: ear, height: m.notch.height)
                .offset(x: 6)
            Spacer(minLength: 0)
            ZStack {
                if let headline {
                    BatteryBadge(level: headline, muted: !connected)
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                } else {
                    Text(connected ? "Connected" : "Disconnected")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(connected ? Color.white.opacity(0.9) : Color.white.opacity(0.45))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .transition(.opacity)
                }
            }
            .frame(width: ear, height: m.notch.height)
            .offset(x: -6)
            .animation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.4, dampingFraction: 0.75),
                       value: headline)
        }
        .frame(width: m.size(for: .toast).width, height: m.notch.height)
        .onAppear { if !reduceMotion { bounce += 1 } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText(headline: headline))
    }

    private func accessibilityText(headline: Int?) -> String {
        let verb = event.isConnect ? "connected" : "disconnected"
        if let headline { return "\(event.device.name) \(verb), battery \(headline) percent" }
        return "\(event.device.name) \(verb)"
    }
}

/// Ring gauge + percent. Green at 20% and above, red below; muted when disconnected.
struct BatteryBadge: View {
    let level: Int
    var muted: Bool = false
    var ring: CGFloat = 16
    var fontSize: CGFloat = 12

    @Environment(\.islandSnapshotMode) private var snapshotMode
    @State private var shown: Double?

    var body: some View {
        let low = level < 20
        let color: Color = muted ? .white.opacity(0.4) : (low ? Color(red: 1, green: 0.27, blue: 0.23)
                                                               : Color(red: 0.2, green: 0.84, blue: 0.35))
        HStack(spacing: 5) {
            ZStack {
                Circle().stroke(color.opacity(0.25), lineWidth: ring * 0.17)
                Circle()
                    .trim(from: 0, to: shown ?? (snapshotMode ? Double(level) / 100 : 0))
                    .stroke(color, style: StrokeStyle(lineWidth: ring * 0.17, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: ring, height: ring)
            Text("\(level)%")
                .font(.system(size: fontSize, weight: .semibold).monospacedDigit())
                .foregroundStyle(muted ? Color.white.opacity(0.45) : Color.white)
        }
        .onAppear {
            withAnimation(.easeOut(duration: 0.6).delay(0.1)) { shown = Double(level) / 100 }
        }
        .onChange(of: level) { _, new in
            withAnimation(.easeOut(duration: 0.4)) { shown = Double(new) / 100 }
        }
    }
}
