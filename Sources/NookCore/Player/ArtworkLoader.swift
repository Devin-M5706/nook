import AppKit

// STUB — owned by the Spotify agent. Keep the public API below; fill in the bodies.

@MainActor
public final class ArtworkLoader {
    public init() {}

    /// Fetch (and cache by URL) the album art. nil on any failure.
    public func image(for url: URL) async -> NSImage? { nil }

    /// A vivid, readable accent colour sampled from the artwork, for tinting the
    /// equaliser bars and progress bar. nil if the image is unusable.
    public nonisolated static func accentColor(of image: NSImage) -> NSColor? { nil }
}
