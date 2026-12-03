import AppKit

/// Loads album art and samples an accent colour from it.
///
/// Images are cached in memory by URL (small LRU) and concurrent requests for the same
/// URL share one download.
@MainActor
public final class ArtworkLoader {
    private let capacity: Int
    private let session: URLSession
    /// Most recently used last.
    private var order: [URL] = []
    private var cache: [URL: NSImage] = [:]
    private var inFlight: [URL: Task<NSImage?, Never>] = [:]

    public init() {
        self.capacity = 20
        self.session = .shared
    }

    /// - Parameter capacity: how many images to keep in memory (at least 1).
    public init(capacity: Int, session: URLSession = .shared) {
        self.capacity = max(1, capacity)
        self.session = session
    }

    /// Number of images currently cached.
    public var cachedCount: Int { cache.count }

    /// The cached image for `url`, without fetching.
    public func cachedImage(for url: URL) -> NSImage? { cache[url] }

    /// Fetch (and cache by URL) the album art. nil on any failure.
    public func image(for url: URL) async -> NSImage? {
        if let hit = cache[url] {
            touch(url)
            return hit
        }
        if let task = inFlight[url] { return await task.value }

        let session = self.session
        let task = Task<NSImage?, Never> { @MainActor in
            let span = Trace.span("artwork.fetch", attributes: ["http.host": .string(url.host ?? "")])
            do {
                let (data, response) = try await session.data(from: url)
                var attrs: [String: TraceValue] = ["bytes": .int(data.count)]
                if let http = response as? HTTPURLResponse {
                    attrs["http.status_code"] = .int(http.statusCode)
                    if !(200..<300).contains(http.statusCode) {
                        span.end(attrs, error: "HTTP \(http.statusCode)")
                        return nil
                    }
                }
                let image = NSImage(data: data)
                span.end(attrs, error: image == nil ? "undecodable image" : nil)
                return image
            } catch {
                span.end(error: (error as NSError).domain + " \((error as NSError).code)")
                return nil
            }
        }
        inFlight[url] = task
        let image = await task.value
        inFlight[url] = nil
        if let image { insert(image, for: url) }
        return image
    }

    private func touch(_ url: URL) {
        if let i = order.firstIndex(of: url) { order.remove(at: i) }
        order.append(url)
    }

    private func insert(_ image: NSImage, for url: URL) {
        cache[url] = image
        touch(url)
        while order.count > capacity {
            let evicted = order.removeFirst()
            cache[evicted] = nil
        }
    }

    // MARK: Accent colour

    /// A vivid, readable accent colour sampled from the artwork, for tinting the
    /// equaliser bars and progress bar. nil if the image is unusable or near-greyscale
    /// (the UI then uses white).
    public nonisolated static func accentColor(of image: NSImage) -> NSColor? {
        let side = 24
        guard let pixels = rgbaPixels(of: image, side: side) else { return nil }
        return accentColor(rgba: pixels, count: side * side)
    }

    nonisolated static let hueBuckets = 12
    nonisolated static let minSaturation: CGFloat = 0.25
    nonisolated static let minBrightness: CGFloat = 0.15
    /// The winning hue must cover at least this share of the image.
    nonisolated static let minShare: CGFloat = 0.05
    nonisolated static let targetMinBrightness: CGFloat = 0.65
    nonisolated static let targetMaxSaturation: CGFloat = 0.85

    /// Core of `accentColor(of:)` over raw RGBA8 pixels (premultiplied alpha ignored for
    /// opaque art). Separate so it's testable without drawing.
    nonisolated static func accentColor(rgba: [UInt8], count: Int) -> NSColor? {
        struct Bucket { var count = 0; var weight: CGFloat = 0; var x: CGFloat = 0; var y: CGFloat = 0; var s: CGFloat = 0; var b: CGFloat = 0 }
        var buckets = [Bucket](repeating: Bucket(), count: hueBuckets)
        var counted = 0
        for i in 0..<count {
            let o = i * 4
            guard o + 3 < rgba.count else { break }
            let a = CGFloat(rgba[o + 3]) / 255
            guard a > 0.5 else { continue }
            counted += 1
            // Un-premultiply.
            let r = CGFloat(rgba[o]) / 255 / a, g = CGFloat(rgba[o + 1]) / 255 / a, bl = CGFloat(rgba[o + 2]) / 255 / a
            let (h, s, v) = hsb(r: min(r, 1), g: min(g, 1), b: min(bl, 1))
            guard s >= minSaturation, v >= minBrightness else { continue }
            let idx = min(hueBuckets - 1, Int(h * CGFloat(hueBuckets)))
            // Weight vivid pixels higher so a vivid accent beats a muddy wash of the same size.
            let w = s * v
            let angle = h * 2 * .pi
            buckets[idx].count += 1
            buckets[idx].weight += w
            buckets[idx].x += cos(angle) * w
            buckets[idx].y += sin(angle) * w
            buckets[idx].s += s * w
            buckets[idx].b += v * w
        }
        guard counted > 0,
              let best = buckets.max(by: { $0.count < $1.count }),
              best.count > 0,
              CGFloat(best.count) >= minShare * CGFloat(counted),
              best.weight > 0
        else { return nil }

        var hue = atan2(best.y, best.x) / (2 * .pi)
        if hue < 0 { hue += 1 }
        let saturation = min(best.s / best.weight, targetMaxSaturation)
        let brightness = max(best.b / best.weight, targetMinBrightness)
        return NSColor(colorSpace: .sRGB, hue: hue, saturation: saturation, brightness: brightness, alpha: 1)
    }

    nonisolated static func hsb(r: CGFloat, g: CGFloat, b: CGFloat) -> (CGFloat, CGFloat, CGFloat) {
        let mx = max(r, g, b), mn = min(r, g, b), d = mx - mn
        var h: CGFloat = 0
        if d > 0 {
            if mx == r { h = ((g - b) / d).truncatingRemainder(dividingBy: 6) }
            else if mx == g { h = (b - r) / d + 2 }
            else { h = (r - g) / d + 4 }
            h /= 6
            if h < 0 { h += 1 }
        }
        let s = mx == 0 ? 0 : d / mx
        return (h, s, mx)
    }

    /// Draw `image` into a side x side sRGB RGBA8 buffer.
    nonisolated static func rgbaPixels(of image: NSImage, side: Int) -> [UInt8]? {
        var rect = CGRect(origin: .zero, size: image.size)
        guard image.size.width > 0, image.size.height > 0,
              let cg = image.cgImage(forProposedRect: &rect, context: nil, hints: nil),
              let space = CGColorSpace(name: CGColorSpace.sRGB)
        else { return nil }
        var buffer = [UInt8](repeating: 0, count: side * side * 4)
        let ok: Bool = buffer.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(data: raw.baseAddress, width: side, height: side,
                                      bitsPerComponent: 8, bytesPerRow: side * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return ok ? buffer : nil
    }
}
