import SwiftUI

struct TapCalibrationView: View {
    let calibrator: TapCalibrator
    @State private var flash = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Calibrate knocks").font(.title2.weight(.semibold))
            VStack(alignment: .leading, spacing: 6) {
                Label("Put the Mac on a table and keep your hands off the keyboard.", systemImage: "1.circle")
                Label("Press Start, then knock twice beside the trackpad, pause a second, and repeat until the bar fills.", systemImage: "2.circle")
                Label("Use the same knock you'll use day to day.", systemImage: "3.circle")
            }
            .font(.callout)
            .foregroundStyle(.secondary)

            meter

            switch calibrator.phase {
            case .ready:
                EmptyView()
            case .recording:
                HStack {
                    ProgressView(value: calibrator.progress)
                    Text("\(calibrator.knocksHeard) heard").monospacedDigit().foregroundStyle(.secondary)
                }
            case .success(let message):
                HStack(spacing: 14) {
                    ZStack {
                        Circle().fill(flash ? Color.green : Color.secondary.opacity(0.2))
                        Image(systemName: "hand.tap.fill").foregroundStyle(flash ? .white : .secondary)
                    }
                    .frame(width: 44, height: 44)
                    .animation(.easeOut(duration: 0.25), value: flash)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(message).font(.callout)
                        Text("Recognised: \(calibrator.hits)").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            case .failure(let message):
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }

            HStack {
                Button("Reset to default") { calibrator.resetToDefault() }
                    .disabled(calibrator.isRecording)
                Spacer()
                Button(calibrator.phase == .ready ? "Start" : "Calibrate again") { calibrator.start() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(calibrator.isRecording)
            }
        }
        .padding(22)
        .frame(width: 440)
        .onChange(of: calibrator.lastHit) {
            flash = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { flash = false }
        }
        .onDisappear { calibrator.cancel() }
    }

    /// Live knock strength, so you can see the Mac feels it.
    private var meter: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.15))
                Capsule()
                    .fill(LinearGradient(colors: [.green, .yellow, .orange], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(6, geo.size.width * calibrator.level))
                    .animation(.linear(duration: 0.05), value: calibrator.level)
            }
        }
        .frame(height: 10)
        .opacity(calibrator.isRecording ? 1 : 0.4)
    }
}
