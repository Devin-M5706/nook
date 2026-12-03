import CoreGraphics
import Foundation
import ImageIO

/// An animated GIF used as the critter (`~/.nook/critter.gif`), takes precedence over
/// `critter.json`. Dark, colourless background pixels (near-black fills, dark-grey
/// ledges) are made transparent so it sits on the black island, and every frame is
/// cropped to the union of what's left so the character fills its slot.
public struct CritterGIF: @unchecked Sendable {
    public let frames: [CGImage]
    /// Seconds each frame shows.
    public let delays: [Double]
    public let duration: Double
    /// Pixel size of every (cropped) frame.
    public let size: CGSize

    public static var customURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".nook/critter.gif")
    }

    /// Frame index at a time offset, looping.
    public func frameIndex(at t: Double) -> Int {
        guard duration > 0 else { return 0 }
        var r = t.truncatingRemainder(dividingBy: duration)
        if r < 0 { r += duration }
        for (i, d) in delays.enumerated() {
            if r < d { return i }
            r -= d
        }
        return frames.count - 1
    }

    /// A pixel is background when it's dark and nearly grey: max channel ≤ `darkLevel`
    /// and channel spread ≤ `greySpread` (0...255). Colourful darks are kept.
    public static func isBackground(r: UInt8, g: UInt8, b: UInt8, darkLevel: UInt8 = 0x50,
                                    greySpread: UInt8 = 18) -> Bool {
        let hi = max(r, g, b), lo = min(r, g, b)
        return hi <= darkLevel && hi - lo <= greySpread
    }

    public static func load(from url: URL = customURL, removeBackground: Bool = true) -> CritterGIF? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let n = CGImageSourceGetCount(src)
        guard n > 0 else { return nil }

        var rgba: [(data: [UInt8], w: Int, h: Int)] = []
        var delays: [Double] = []
        var minX = Int.max, minY = Int.max, maxX = -1, maxY = -1

        for i in 0..<n {
            guard let img = CGImageSourceCreateImageAtIndex(src, i, nil) else { continue }
            let w = img.width, h = img.height
            var px = [UInt8](repeating: 0, count: w * h * 4)
            let drawn = px.withUnsafeMutableBytes { buf -> Bool in
                guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                          bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
                return true
            }
            guard drawn else { continue }
            for y in 0..<h {
                for x in 0..<w {
                    let o = (y * w + x) * 4
                    if removeBackground, isBackground(r: px[o], g: px[o + 1], b: px[o + 2]) {
                        px[o] = 0; px[o + 1] = 0; px[o + 2] = 0; px[o + 3] = 0
                    }
                    if px[o + 3] > 0 {
                        minX = min(minX, x); maxX = max(maxX, x)
                        minY = min(minY, y); maxY = max(maxY, y)
                    }
                }
            }
            rgba.append((px, w, h))

            let props = CGImageSourceCopyPropertiesAtIndex(src, i, nil) as? [CFString: Any]
            let gif = props?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            var d = (gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double)
                ?? (gif?[kCGImagePropertyGIFDelayTime] as? Double) ?? 0.1
            if d < 0.02 { d = 0.1 }   // browsers treat ~0 delays as 100 ms
            delays.append(d)
        }
        guard !rgba.isEmpty, maxX >= minX, maxY >= minY else { return nil }

        let cw = maxX - minX + 1, ch = maxY - minY + 1
        var frames: [CGImage] = []
        for f in rgba {
            var crop = [UInt8](repeating: 0, count: cw * ch * 4)
            for y in 0..<ch where minY + y < f.h {
                for x in 0..<cw where minX + x < f.w {
                    let s = ((minY + y) * f.w + (minX + x)) * 4, d = (y * cw + x) * 4
                    crop[d] = f.data[s]; crop[d + 1] = f.data[s + 1]
                    crop[d + 2] = f.data[s + 2]; crop[d + 3] = f.data[s + 3]
                }
            }
            guard let provider = CGDataProvider(data: Data(crop) as CFData),
                  let image = CGImage(width: cw, height: ch, bitsPerComponent: 8, bitsPerPixel: 32,
                                      bytesPerRow: cw * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                      provider: provider, decode: nil, shouldInterpolate: false,
                                      intent: .defaultIntent) else { continue }
            frames.append(image)
        }
        guard frames.count == delays.count else { return nil }
        return CritterGIF(frames: frames, delays: delays, duration: delays.reduce(0, +),
                          size: CGSize(width: cw, height: ch))
    }
}
