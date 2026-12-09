import NookCore
import SwiftUI

/// The hovered island: page dots under the notch band, then the current page. Pages
/// slide horizontally (by direction of travel, see `PageSwitcher`) with a blur-fade on
/// the model's spring.
struct ExpandedView: View {
    let model: IslandModel
    let namespace: Namespace.ID

    var body: some View {
        let m = model.metrics
        let size = m.size(for: .expanded, layout: model.state.layout)
        VStack(spacing: 0) {
            // The band the hardware notch covers. Nothing important goes here.
            Color.clear.frame(height: m.notch.height)
            PageDots(model: model)
                .frame(height: 10)
                .frame(maxWidth: .infinity)
                .overlay(alignment: .trailing) { updatePill }
            PageSwitcher(key: model.page, forward: model.pageForward) { page in
                switch page {
                case .music: MusicPageView(model: model, namespace: namespace)
                case .claude: ClaudePageView(model: model)
                case .timer: TimerPageView(model: model)
                }
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 8)
            .frame(maxHeight: .infinity)
        }
        .frame(width: size.width, height: size.height)
    }

    /// An overlay, so the header row and every page keep their height. Nudged up into the
    /// notch band's ear, which the hardware notch doesn't cover at the edges.
    @ViewBuilder private var updatePill: some View {
        #if !APP_STORE
        if let updater = model.updater {
            UpdatePillView(updater: updater)
                .padding(.trailing, 16)
                .offset(y: -6)
        }
        #endif
    }
}

/// The music page: the full player, or an empty state.
private struct MusicPageView: View {
    let model: IslandModel
    let namespace: Namespace.ID

    var body: some View {
        Group {
            if !model.snapshot.isRunning {
                EmptyPlayerView(
                    symbol: "music.note",
                    title: "Spotify isn't open",
                    subtitle: "Play something to see it here.",
                    buttonTitle: "Open Spotify",
                    action: model.openSpotify)
            } else if model.snapshot.track == nil {
                EmptyPlayerView(
                    symbol: "music.note.list",
                    title: "Nothing playing",
                    subtitle: "Pick a song in Spotify.",
                    buttonTitle: nil,
                    action: {})
            } else {
                PlayerView(model: model, namespace: namespace)
            }
        }
        .frame(maxHeight: .infinity)
    }
}

// MARK: - Player

private struct PlayerView: View {
    let model: IslandModel
    let namespace: Namespace.ID

    var body: some View {
        let snap = model.snapshot
        VStack(spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                ArtworkView(image: model.artwork, accent: model.accent, cornerRadius: 12)
                    .matchedGeometryEffect(id: "artwork", in: namespace)
                    .frame(width: 60, height: 60)
                    .shadow(color: model.accent.opacity(0.45), radius: 12, y: 2)
                VStack(alignment: .leading, spacing: 2) {
                    Text(snap.track?.title ?? "")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                    Text(snap.track?.artist ?? "")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.58))
                }
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
                OutputIndicator(model: model)
            }
            ScrubberView(model: model)
            HStack(spacing: 0) {
                TransportControls(model: model)
                Spacer(minLength: 16)
                VolumeView(model: model)
                    .frame(width: 150)
            }
        }
    }
}

/// AirPods symbol when the output is AirPods (else a speaker), plus battery if known.
private struct OutputIndicator: View {
    let model: IslandModel

    var body: some View {
        let name = model.outputDeviceName
        // CoreAudio and IOBluetooth usually agree on the name, but not always (curly vs
        // straight apostrophes, suffixes). Fall back to the only connected AirPods.
        let exact = name.flatMap { n in model.connectedDevices.first { $0.name == n } }
        let airpods = model.connectedDevices.filter { $0.kind.isAirPods }
        let device = exact ?? (name.map(AudioDevice.kind(forName:))?.isAirPods == true && airpods.count == 1
                               ? airpods.first : nil)
        let kind = device?.kind ?? name.map(AudioDevice.kind(forName:)) ?? .other
        let symbol = kind.isAirPods ? kind.symbolName
            : (device != nil && kind != .other ? kind.symbolName : "speaker.wave.2.fill")
        VStack(alignment: .trailing, spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.white.opacity(0.8))
            if let level = device?.battery?.headline {
                BatteryBadge(level: level, ring: 10, fontSize: 10)
            }
        }
        .frame(minWidth: 34, alignment: .trailing)
        .help(name ?? "Output")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name.map { "Output: \($0)" } ?? "Output")
    }
}

// MARK: - Scrubber

private struct ScrubberView: View {
    let model: IslandModel
    @State private var override: Double?

    var body: some View {
        let snap = model.snapshot
        // One view identity whatever the state, so the slider's drag state survives a
        // play/pause mid-drag. Paused, the timeline effectively never ticks.
        TimelineView(.periodic(from: .now, by: snap.isPlaying ? 1 : 86_400)) { ctx in
            row(position: snap.livePosition(at: ctx.date))
        }
    }

    private func row(position: TimeInterval) -> some View {
        let duration = max(model.snapshot.track?.duration ?? 0, 0)
        let fraction = duration > 0 ? position / duration : 0
        let shownPos = override.map { $0 * duration } ?? position
        return HStack(spacing: 10) {
            Text(TimeText.format(shownPos))
                .frame(width: 38, alignment: .trailing)
            CapsuleSlider(value: fraction, override: $override, tint: model.accent,
                          onChange: nil,
                          onCommit: { v in model.seek(to: v * duration) })
            Text("-" + TimeText.format(max(0, duration - shownPos)))
                .frame(width: 38, alignment: .leading)
        }
        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
        .foregroundStyle(.white.opacity(0.55))
    }
}

// MARK: - Transport

private struct TransportControls: View {
    let model: IslandModel

    var body: some View {
        let snap = model.snapshot
        HStack(spacing: 4) {
            ModeToggle(symbol: "shuffle", on: snap.shuffling, name: "Shuffle", action: model.toggleShuffle)
            IslandButton("backward.fill", size: 15, diameter: 32, help: "Previous", action: model.previous)
            IslandButton(diameter: 38, help: snap.isPlaying ? "Pause" : "Play", action: model.playPause) {
                Image(systemName: snap.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
                    .contentTransition(.symbolEffect(.replace))
            }
            IslandButton("forward.fill", size: 15, diameter: 32, help: "Next", action: model.next)
            ModeToggle(symbol: "repeat", on: snap.repeating, name: "Repeat", action: model.toggleRepeat)
        }
        .offset(x: -6) // optical: align the shuffle glyph, not its hover circle, with the art
    }
}

/// Shuffle / repeat, the way Spotify draws them: white when off, green with a dot
/// underneath when on. Fixed colours, not the artwork accent, so on/off always reads.
private struct ModeToggle: View {
    static let spotifyGreen = Color(red: 0x1E / 255, green: 0xD7 / 255, blue: 0x60 / 255)

    let symbol: String
    let on: Bool
    let name: String
    let action: () -> Void

    var body: some View {
        IslandButton(diameter: 28, help: "\(name) \(on ? "on" : "off")", action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(on ? Self.spotifyGreen : .white)
                .overlay(alignment: .bottom) {
                    Circle()
                        .fill(Self.spotifyGreen)
                        .frame(width: 3.5, height: 3.5)
                        .offset(y: 7)
                        .opacity(on ? 1 : 0)
                }
                .animation(.easeOut(duration: 0.18), value: on)
        }
    }
}

// MARK: - Volume

private struct VolumeView: View {
    let model: IslandModel
    @State private var override: Double?

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "speaker.fill")
                .font(.system(size: 9))
            CapsuleSlider(value: Double(model.snapshot.volume) / 100, override: $override,
                          tint: .white.opacity(0.92),
                          onChange: { v in model.setVolume(Int((v * 100).rounded())) },
                          onCommit: { v in model.setVolume(Int((v * 100).rounded())) })
            Image(systemName: "speaker.wave.3.fill")
                .font(.system(size: 9))
        }
        .foregroundStyle(.white.opacity(0.55))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Volume")
        .accessibilityValue("\(model.snapshot.volume) percent")
        .accessibilityAdjustableAction { dir in
            let step = dir == .increment ? 10 : -10
            model.setVolume(min(100, max(0, model.snapshot.volume + step)))
        }
    }
}

// MARK: - Empty states

private struct EmptyPlayerView: View {
    let symbol: String
    let title: String
    let subtitle: String
    let buttonTitle: String?
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(LinearGradient(colors: [Color(white: 0.2), Color(white: 0.11)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                Image(systemName: symbol)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.6))
            }
            .frame(width: 60, height: 60)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let buttonTitle {
                Button(action: action) {
                    Text(buttonTitle)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(.white.opacity(hovering ? 1 : 0.9)))
                        .contentShape(Capsule())
                }
                .buttonStyle(PressScaleStyle())
                .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hovering = h } }
            }
        }
    }
}
