import AppKit
import Foundation
import Testing
@testable import NookCore

private func solid(_ color: NSColor, size: CGFloat = 64) -> NSImage {
    NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
        color.setFill()
        rect.fill()
        return true
    }
}

/// Left `fraction` of the image in `a`, the rest in `b`.
private func split(_ a: NSColor, _ b: NSColor, fraction: CGFloat) -> NSImage {
    NSImage(size: NSSize(width: 100, height: 100), flipped: false) { rect in
        b.setFill(); rect.fill()
        a.setFill(); NSRect(x: 0, y: 0, width: rect.width * fraction, height: rect.height).fill()
        return true
    }
}

private func hsb(_ c: NSColor) -> (h: CGFloat, s: CGFloat, b: CGFloat) {
    let c = c.usingColorSpace(.sRGB)!
    return (c.hueComponent, c.saturationComponent, c.brightnessComponent)
}

@Suite struct ArtworkAccentTests {
    @Test func solidRedIsReddish() throws {
        let c = try #require(ArtworkLoader.accentColor(of: solid(.init(srgbRed: 1, green: 0, blue: 0, alpha: 1))))
        let (h, s, b) = hsb(c)
        #expect(h < 0.04 || h > 0.96)
        #expect(s > 0.5 && s <= 0.851)
        #expect(b >= 0.649)
    }

    @Test func greyscaleIsNil() {
        #expect(ArtworkLoader.accentColor(of: solid(.init(srgbRed: 0.5, green: 0.5, blue: 0.5, alpha: 1))) == nil)
        #expect(ArtworkLoader.accentColor(of: solid(.black)) == nil)
        #expect(ArtworkLoader.accentColor(of: solid(.white)) == nil)
    }

    @Test func darkBlueIsBrightenedToReadOnBlack() throws {
        let c = try #require(ArtworkLoader.accentColor(of: solid(.init(srgbRed: 0.05, green: 0.1, blue: 0.4, alpha: 1))))
        let (h, _, b) = hsb(c)
        #expect(h > 0.55 && h < 0.72)
        #expect(b >= 0.649)
    }

    @Test func mostPopulousSaturatedHueWins() throws {
        // 70% green, 30% red: green wins.
        let c = try #require(ArtworkLoader.accentColor(of: split(.init(srgbRed: 0, green: 0.8, blue: 0, alpha: 1),
                                                                 .init(srgbRed: 0.9, green: 0, blue: 0, alpha: 1), fraction: 0.7)))
        let h = hsb(c).h
        #expect(h > 0.25 && h < 0.42)
    }

    @Test func greyArtWithAColourfulSliverStillFindsIt() throws {
        // Mostly grey cover, 20% orange: the grey is ignored, orange is the accent.
        let c = try #require(ArtworkLoader.accentColor(of: split(.init(srgbRed: 1, green: 0.5, blue: 0, alpha: 1),
                                                                 .init(white: 0.3, alpha: 1), fraction: 0.2)))
        let h = hsb(c).h
        #expect(h > 0.04 && h < 0.13)
    }

    @Test func emptyImageIsNil() {
        #expect(ArtworkLoader.accentColor(of: NSImage()) == nil)
    }
}

@MainActor
@Suite struct ArtworkCacheTests {
    private func writePNG(_ image: NSImage, to url: URL) throws {
        var rect = CGRect(origin: .zero, size: image.size)
        let cg = try #require(image.cgImage(forProposedRect: &rect, context: nil, hints: nil))
        let data = try #require(NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]))
        try data.write(to: url)
    }

    private func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nook-artwork-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func cachesByURL() async throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("a.png")
        try writePNG(solid(.red, size: 8), to: url)

        let loader = ArtworkLoader()
        #expect(await loader.image(for: url) != nil)
        // Second load is served from memory even though the file is gone.
        try FileManager.default.removeItem(at: url)
        #expect(await loader.image(for: url) != nil)
        #expect(loader.cachedCount == 1)
    }

    @Test func failureIsNilAndNotCached() async throws {
        let loader = ArtworkLoader()
        let url = URL(fileURLWithPath: "/nonexistent/nook-\(UUID().uuidString).png")
        #expect(await loader.image(for: url) == nil)
        #expect(loader.cachedCount == 0)
    }

    @Test func evictsLeastRecentlyUsed() async throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let urls = (0..<3).map { dir.appendingPathComponent("\($0).png") }
        for u in urls { try writePNG(solid(.blue, size: 4), to: u) }

        let loader = ArtworkLoader(capacity: 2)
        _ = await loader.image(for: urls[0])
        _ = await loader.image(for: urls[1])
        _ = await loader.image(for: urls[0])   // touch 0, so 1 is now least recent
        _ = await loader.image(for: urls[2])   // evicts 1
        #expect(loader.cachedCount == 2)
        #expect(loader.cachedImage(for: urls[0]) != nil)
        #expect(loader.cachedImage(for: urls[1]) == nil)
        #expect(loader.cachedImage(for: urls[2]) != nil)
    }

    @Test func concurrentRequestsShareOneResult() async throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("c.png")
        try writePNG(solid(.green, size: 8), to: url)

        let loader = ArtworkLoader()
        async let a = loader.image(for: url)
        async let b = loader.image(for: url)
        let (ia, ib) = await (a, b)
        #expect(ia != nil && ib != nil)
        #expect(ia === ib)
    }
}
