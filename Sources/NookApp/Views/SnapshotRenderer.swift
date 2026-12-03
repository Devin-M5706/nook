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
                  toast: DeviceEvent? = nil, output: String? = "Test AirPods Pro",
                  page: IslandPage = .music, claude: ClaudeSnapshot? = nil,
                  claudeToast: ClaudeSession? = nil) -> IslandModel {
            let model = IslandModel(metrics: metrics)
            model.apply(snapshot: snap)
            model.apply(devices: [pods])
            model.apply(outputDeviceName: output)
            model.setPreview(artwork: snap.track == nil ? nil : artwork,
                             accent: snap.track == nil ? .white : accent,
                             hovering: hovering, toast: toast, page: page, claude: claude,
                             claudeToast: claudeToast)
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
            ("12-expanded-music-tabs-claude-busy", make(playing, hovering: true, claude: claudeBusy)),
            ("13-expanded-claude", make(playing, hovering: true, page: .claude, claude: claudeBusy)),
            ("14-expanded-claude-many", make(playing, hovering: true, page: .claude, claude: claudeMany)),
            ("15-expanded-claude-idle-no-usage", make(playing, hovering: true, page: .claude,
                                                      claude: claudeIdleNoUsage)),
            ("16-expanded-claude-not-found", make(playing, hovering: true, page: .claude, claude: .empty)),
            ("17-compact-claude", make(.notRunning, page: .claude, claude: claudeBusy)),
            ("18-compact-claude-no-window", make(.notRunning, page: .claude, claude: claudeIdleNoUsage
                .withBusy())),
            ("19-toast-claude-done", make(playing, claude: claudeBusy, claudeToast: claudeBusy.sessions[1])),
        ]

        _ = write(SparkFrames(), to: outputDir.appendingPathComponent("20-spark-frames.png"))
        _ = write(CritterSheet(sprite: .builtin), to: outputDir.appendingPathComponent("21-critter-builtin.png"))
        _ = write(CritterSheet(sprite: Critter.sprite), to: outputDir.appendingPathComponent("22-critter-active.png"))
        print("wrote \(outputDir.appendingPathComponent("20-spark-frames.png").path)")

        for (name, model) in shots {
            let url = outputDir.appendingPathComponent("\(name).png")
            if write(SnapshotCanvas(model: model), to: url) {
                print("wrote \(url.path)")
            } else {
                print("FAILED \(url.path)")
            }
        }
    }

    // MARK: Claude sample data (synthetic names only)

    static func sampleUsage(now: Date = Date()) -> UsageSummary {
        let cal = Calendar.current
        let hour = cal.dateInterval(of: .hour, for: now)!.start
        let shape = [0, 0, 0, 0, 0, 0, 0, 0, 120, 340, 610, 880, 420, 260, 0, 0,
                     150, 720, 1_150, 960, 540, 1_320, 1_580, 900]
        let hourly = shape.enumerated().map { i, k in
            HourBucket(start: hour.addingTimeInterval(Double(i - 23) * 3600), tokens: k * 1000)
        }
        let start = now.addingTimeInterval(-(2 * 3600 + 46 * 60))
        let window = UsageWindow(start: start, end: start.addingTimeInterval(5 * 3600),
                                 tokens: TokenCounts(input: 38_000, output: 212_000, cacheCreation: 410_000,
                                                     cacheRead: 3_600_000))
        return UsageSummary(
            today: TokenCounts(input: 96_000, output: 540_000, cacheCreation: 1_100_000, cacheRead: 6_900_000),
            window: window, hourly: hourly,
            byModel: [
                ModelUsage(model: "claude-opus-5-5", tokens: TokenCounts(output: 420_000, cacheRead: 6_100_000)),
                ModelUsage(model: "claude-sonnet-4-5", tokens: TokenCounts(output: 96_000, cacheRead: 1_600_000)),
                ModelUsage(model: "claude-haiku-4-5", tokens: TokenCounts(output: 24_000, cacheRead: 240_000)),
            ])
    }

    static func sampleSession(_ pid: Int32, name: String?, project: String, busy: Bool,
                              minutes: Double) -> ClaudeSession {
        let now = Date()
        return ClaudeSession(pid: pid, sessionId: "sample-\(pid)", name: name,
                             cwd: "/Users/sample/code/\(project)", isBusy: busy,
                             startedAt: now.addingTimeInterval(-minutes * 60), updatedAt: now)
    }

    static var claudeBusy: ClaudeSnapshot {
        ClaudeSnapshot(sessions: [
            sampleSession(4101, name: "refactor-auth", project: "demo-app", busy: true, minutes: 42),
            sampleSession(4102, name: nil, project: "demo-app", busy: false, minutes: 131),
        ], usage: sampleUsage(), available: true)
    }

    static var claudeMany: ClaudeSnapshot {
        ClaudeSnapshot(sessions: [
            sampleSession(4101, name: "refactor-auth", project: "demo-app", busy: true, minutes: 42),
            sampleSession(4102, name: nil, project: "demo-app", busy: false, minutes: 131),
            sampleSession(4103, name: "fix-flaky-tests-in-the-payment-pipeline", project: "sample-api",
                          busy: true, minutes: 7),
            sampleSession(4104, name: "docs-pass", project: "sample-site", busy: false, minutes: 1500),
            sampleSession(4105, name: nil, project: "scratch", busy: false, minutes: 0.5),
        ], usage: sampleUsage(), available: true)
    }

    static var claudeIdleNoUsage: ClaudeSnapshot {
        ClaudeSnapshot(sessions: [
            sampleSession(4102, name: nil, project: "demo-app", busy: false, minutes: 12),
        ], usage: nil, available: true)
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

private extension ClaudeSnapshot {
    func withBusy() -> ClaudeSnapshot {
        var c = self
        c.sessions = c.sessions.map { var s = $0; s.isBusy = true; return s }
        return c
    }
}

/// Every spinner frame, large, plus the rest glyph and the done end state.
private struct SparkFrames: View {
    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 18) {
                ForEach(0..<ClaudeSpark.glyphs.count, id: \.self) { i in
                    ClaudeSpark(active: true, size: 30,
                                frozenTime: (Double(i) + 0.5) * ClaudeSpark.frameInterval)
                }
                ClaudeSpark(active: false, size: 30)
                ClaudeDoneSpark(size: 30)
            }
            HStack(spacing: 18) {
                ForEach([0.0, 0.45, 0.9, 1.35], id: \.self) { t in
                    ClaudeSpark(active: true, size: 14, frozenTime: 4 * ClaudeSpark.frameInterval + t)
                }
                ClaudeStatusVerb(active: true, seed: 0)
                ClaudeStatusVerb(active: false)
            }
        }
        .padding(24)
        .background(Color.black)
        .environment(\.islandSnapshotMode, true)
        .environment(\.colorScheme, .dark)
    }
}

/// Every frame of every critter state, one row per state.
private struct CritterSheet: View {
    let sprite: CritterSprite

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(CritterSprite.State.allCases, id: \.self) { state in
                HStack(spacing: 14) {
                    Text(state.rawValue).font(.system(size: 11, weight: .medium).monospaced())
                        .foregroundStyle(.white.opacity(0.6)).frame(width: 60, alignment: .leading)
                    ForEach(0..<sprite.animation(state).frames.count, id: \.self) { i in
                        PixelCritter(state: state, height: 54, sprite: sprite, frozenFrame: i, useGIF: false)
                            .background(Color.white.opacity(0.04))
                    }
                }
            }
        }
        .padding(20)
        .background(Color.black)
        .environment(\.colorScheme, .dark)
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
