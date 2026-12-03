import AppKit
import NookCore
import SwiftUI

/// Offline rendering of every island mode to PNG, for visual checks and README
/// screenshots. `Nook --snapshot <dir>`. No Spotify, no Bluetooth: sample data only.
@MainActor
enum SnapshotRenderer {
    static func run(outputDir: URL) {
        let fm = FileManager.default
        try? fm.createDirectory(at: outputDir, withIntermediateDirectories: true)

        let metrics: IslandMetrics = {
            if let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) {
                return IslandMetrics(screen: screen)
            }
            return IslandMetrics(notch: CGSize(width: 185, height: 32), hasNotch: true)
        }()

        let art = gradientArtwork()
        let accent = Color(red: 0.98, green: 0.45, blue: 0.62)
        let pods = AudioDevice(address: "aa-bb-cc-dd-ee-01", name: "Test AirPods Pro", kind: .airpodsPro,
                               battery: Battery(left: 82, right: 78, caseLevel: 55))
        let lowPods = AudioDevice(address: "aa-bb-cc-dd-ee-02", name: "Test Headphones", kind: .headphones,
                                  battery: Battery(single: 12))
        let noBattery = AudioDevice(address: "aa-bb-cc-dd-ee-03", name: "Test Speaker", kind: .speaker)

        let track = Track(id: "sample:1", title: "Midnight Signals Over the Harbour",
                          artist: "Test Artist", album: "Sample Album", artworkURL: nil, duration: 214)
        let playing = PlayerSnapshot(isRunning: true, state: .playing, track: track, position: 71,
                                     capturedAt: Date(), volume: 62, shuffling: true, repeating: false)
        var paused = playing
        paused.state = .paused
        let empty = PlayerSnapshot(isRunning: true, state: .stopped, track: nil, position: 0,
                                   capturedAt: Date(), volume: 50, shuffling: false, repeating: false)

        func make(_ snap: PlayerSnapshot, artwork: NSImage? = art, hovering: Bool = false,
                  toast: DeviceEvent? = nil, output: String? = "Test AirPods Pro") -> IslandModel {
            let model = IslandModel(metrics: metrics)
            model.apply(snapshot: snap)
            model.apply(devices: [pods])
            model.apply(outputDeviceName: output)
            model.setPreview(artwork: snap.track == nil ? nil : artwork,
                             accent: snap.track == nil ? .white : accent,
                             hovering: hovering, toast: toast)
            return model
        }

        let shots: [(String, IslandModel)] = [
            ("1-idle", make(.notRunning)),
            ("2-compact-playing", make(playing)),
            ("3-compact-paused", make(paused)),
            ("4-expanded-playing", make(playing, hovering: true)),
            ("5-expanded-paused-speaker", make(paused, hovering: true, output: "MacBook Pro Speakers")),
            ("6-expanded-not-running", make(.notRunning, hovering: true)),
            ("7-expanded-nothing-playing", make(empty, hovering: true)),
            ("8-toast-connected", make(.notRunning, toast: .connected(pods))),
            ("9-toast-connected-low", make(playing, toast: .connected(lowPods))),
            ("10-toast-connected-no-battery", make(.notRunning, toast: .connected(noBattery))),
            ("11-toast-disconnected", make(playing, toast: .disconnected(pods))),
        ]

        for (name, model) in shots {
            let url = outputDir.appendingPathComponent("\(name).png")
            if write(SnapshotCanvas(model: model), to: url) {
                print("wrote \(url.path)")
            } else {
                print("FAILED \(url.path)")
            }
        }
    }

    private static func write<V: View>(_ view: V, to url: URL) -> Bool {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        renderer.isOpaque = true
        guard let cg = renderer.cgImage else { return false }
        let rep = NSBitmapImageRep(cgImage: cg)
        guard let data = rep.representation(using: .png, properties: [:]) else { return false }
        return (try? data.write(to: url)) != nil
    }

    /// A stand-in album cover: diagonal gradient with a soft highlight.
    static func gradientArtwork() -> NSImage {
        let size = NSSize(width: 300, height: 300)
        return NSImage(size: size, flipped: false) { rect in
            let g = NSGradient(colors: [
                NSColor(calibratedRed: 0.99, green: 0.42, blue: 0.55, alpha: 1),
                NSColor(calibratedRed: 0.55, green: 0.25, blue: 0.85, alpha: 1),
                NSColor(calibratedRed: 0.12, green: 0.15, blue: 0.45, alpha: 1),
            ])
            g?.draw(in: rect, angle: -50)
            let glow = NSGradient(colors: [NSColor(white: 1, alpha: 0.55), NSColor(white: 1, alpha: 0)])
            glow?.draw(fromCenter: NSPoint(x: rect.width * 0.32, y: rect.height * 0.7), radius: 0,
                       toCenter: NSPoint(x: rect.width * 0.32, y: rect.height * 0.7), radius: rect.width * 0.45,
                       options: [])
            return true
        }
    }
}

/// The island over a fake menu bar + hardware notch, cropped to the interesting area.
private struct SnapshotCanvas: View {
    let model: IslandModel

    var body: some View {
        let notch = model.metrics.notch
        ZStack(alignment: .top) {
            LinearGradient(colors: [Color(white: 0.24), Color(white: 0.16)],
                           startPoint: .top, endPoint: .bottom)
            // Menu bar strip.
            Rectangle().fill(Color(white: 0.30)).frame(height: notch.height)
            // The hardware notch the island grows out of.
            UnevenRoundedRectangle(bottomLeadingRadius: 9, bottomTrailingRadius: 9, style: .continuous)
                .fill(.black)
                .frame(width: notch.width, height: notch.height)
            IslandView(model: model)
        }
        .frame(width: IslandMetrics.panelSize.width,
               height: model.metrics.size(for: model.mode).height + 48, alignment: .top)
        .clipped()
        .environment(\.islandSnapshotMode, true)
    }
}
