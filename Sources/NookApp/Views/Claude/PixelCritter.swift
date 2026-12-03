import NookCore
import SwiftUI

/// The sprite in use: `~/.nook/critter.json` if present and valid, else Nook's own.
@MainActor
enum Critter {
    static let sprite = CritterSprite.load()
}

/// Draws a `CritterSprite` state with crisp square pixels.
///
/// Animates only when `animate` is true (and Reduce Motion is off); otherwise it draws
/// the state's first frame with no timeline, so an idle island costs nothing. `.done`
/// plays once from when the view appears, then holds its last frame.
struct PixelCritter: View {
    var state: CritterSprite.State
    /// Height in points; width follows the sprite's aspect ratio.
    var height: CGFloat
    var animate = true
    var sprite: CritterSprite = Critter.sprite
    /// Snapshot rendering: draw this frame index, no timeline.
    var frozenFrame: Int?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = Date()

    var body: some View {
        let anim = sprite.animation(state)
        let px = height / CGFloat(max(sprite.height, 1))
        let size = CGSize(width: px * CGFloat(sprite.width), height: height)
        Group {
            if let frozenFrame {
                canvas(anim.frames[frozenFrame % anim.frames.count], px: px)
            } else if animate, !reduceMotion, anim.frames.count > 1 {
                TimelineView(.animation(minimumInterval: 1 / anim.fps)) { ctx in
                    canvas(anim.frames[index(anim, at: ctx.date)], px: px)
                }
            } else {
                canvas(anim.frames[state == .done ? anim.frames.count - 1 : 0], px: px)
            }
        }
        .frame(width: size.width, height: size.height)
        .onAppear { appeared = Date() }
        .onChange(of: state) { appeared = Date() }
        .accessibilityHidden(true)
    }

    private func index(_ anim: CritterSprite.Animation, at date: Date) -> Int {
        let n = anim.frames.count
        if state == .done {
            let i = Int(date.timeIntervalSince(appeared) * anim.fps)
            return min(max(i, 0), n - 1)
        }
        return Int(date.timeIntervalSinceReferenceDate * anim.fps) % n
    }

    private func canvas(_ rows: [String], px: CGFloat) -> some View {
        let sprite = self.sprite
        return Canvas(rendersAsynchronously: false) { gc, size in
            let frameW = rows.map(\.count).max() ?? 0
            // Bottom-centred in the sprite's box, snapped to whole pixels.
            let x0 = (CGFloat(sprite.width - frameW) / 2).rounded(.down)
            let y0 = CGFloat(sprite.height - rows.count)
            for (r, row) in rows.enumerated() {
                for (c, ch) in row.enumerated() where !CritterSprite.isTransparent(ch) {
                    guard let rgba = sprite.palette[ch] else { continue }
                    // A hair of overlap hides seams between pixels when scaled.
                    let rect = CGRect(x: (x0 + CGFloat(c)) * px, y: (y0 + CGFloat(r)) * px,
                                      width: px + 0.25, height: px + 0.25)
                    gc.fill(Path(rect), with: .color(Color(.sRGB, red: rgba.r, green: rgba.g,
                                                           blue: rgba.b, opacity: rgba.a)))
                }
            }
        }
    }
}
