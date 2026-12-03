import NookCore
import SwiftUI

/// Optional art for the timer: `~/.nook/timer.gif`, loaded once. Nook never ships one;
/// without it the timer draws its ring and bell.
@MainActor
enum TimerArt {
    static var url: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".nook/timer.gif")
    }

    /// Loaded on first use and cached; nil when the file is missing or unreadable.
    static let gif: CritterGIF? = CritterGIF.load(from: url)
}

/// Plays a `CritterGIF` at a height, the way `PixelCritter` plays the critter GIF: a
/// timeline only while animating (and Reduce Motion is off), else the first frame.
struct TimerGIFView: View {
    let gif: CritterGIF
    var height: CGFloat
    var animate = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.islandSnapshotMode) private var snapshotMode

    var body: some View {
        let width = height * gif.size.width / max(gif.size.height, 1)
        Group {
            if animate, !reduceMotion, !snapshotMode, gif.frames.count > 1 {
                TimelineView(.animation(minimumInterval: 0.03)) { ctx in
                    frame(gif.frames[gif.frameIndex(at: ctx.date.timeIntervalSinceReferenceDate)])
                }
            } else {
                frame(gif.frames[0])
            }
        }
        .frame(width: width, height: height)
        .accessibilityHidden(true)
    }

    private func frame(_ image: CGImage) -> some View {
        Image(decorative: image, scale: 1)
            .resizable()
            .interpolation(.none)
            .aspectRatio(contentMode: .fit)
    }
}
