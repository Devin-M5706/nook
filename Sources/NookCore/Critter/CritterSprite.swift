import Foundation

/// A tiny pixel-art character for the Claude page, animated per state.
///
/// Sprites are text grids: each character is one pixel, looked up in `palette`;
/// `.` and space are transparent. Frames within a state may differ in size: they're
/// drawn bottom-centred in a box as big as the largest frame of any state, so the
/// critter stands on the same baseline whatever it's doing.
///
/// Nook ships an original critter. Drop a `critter.json` in `~/.nook/` to use your own:
///
/// ```json
/// { "palette": { "o": "#D97757", "k": "#141413" },
///   "states": { "idle":   { "fps": 3, "frames": [["oooo", "okko", "o..o"]] },
///               "typing": { "fps": 6, "frames": [[...], [...]] } } }
/// ```
/// States: `typing` (a session is working), `idle`, `sleeping` (no sessions), `done`
/// (plays once when a session finishes). Missing states fall back to `idle`.
public struct CritterSprite: Equatable, Sendable {
    public struct RGBA: Equatable, Sendable {
        public var r, g, b, a: Double

        public init(r: Double, g: Double, b: Double, a: Double = 1) {
            self.r = r; self.g = g; self.b = b; self.a = a
        }

        /// "#RRGGBB" or "#RRGGBBAA".
        public init?(hex: String) {
            var s = hex.trimmingCharacters(in: .whitespaces)
            if s.hasPrefix("#") { s.removeFirst() }
            guard s.count == 6 || s.count == 8, let v = UInt64(s, radix: 16) else { return nil }
            if s.count == 6 {
                self.init(r: Double((v >> 16) & 0xFF) / 255, g: Double((v >> 8) & 0xFF) / 255,
                          b: Double(v & 0xFF) / 255)
            } else {
                self.init(r: Double((v >> 24) & 0xFF) / 255, g: Double((v >> 16) & 0xFF) / 255,
                          b: Double((v >> 8) & 0xFF) / 255, a: Double(v & 0xFF) / 255)
            }
        }
    }

    public enum State: String, CaseIterable, Sendable {
        case typing, idle, sleeping, done
    }

    public struct Animation: Equatable, Sendable {
        public var fps: Double
        /// Each frame is rows of pixel characters.
        public var frames: [[String]]

        public init(fps: Double, frames: [[String]]) {
            self.fps = fps
            self.frames = frames
        }
    }

    public enum LoadError: Error, Equatable {
        case invalidJSON
        case badColor(String)
        case badPaletteKey(String)
        case noFrames
        case unknownPixel(Character)
    }

    public var palette: [Character: RGBA]
    public var animations: [State: Animation]
    /// Size of the box every frame is drawn in, in pixels.
    public let width: Int
    public let height: Int

    public init(palette: [Character: RGBA], animations: [State: Animation]) {
        self.palette = palette
        self.animations = animations
        let frames = animations.values.flatMap(\.frames)
        width = frames.map { $0.map(\.count).max() ?? 0 }.max() ?? 0
        height = frames.map(\.count).max() ?? 0
    }

    /// The animation for a state, falling back to idle, then to anything.
    public func animation(_ state: State) -> Animation {
        animations[state] ?? animations[.idle] ?? animations.values.first ?? Animation(fps: 1, frames: [[]])
    }

    public static func isTransparent(_ c: Character) -> Bool { c == "." || c == " " }

    // MARK: Loading

    /// `~/.nook/critter.json`
    public static var customURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".nook/critter.json")
    }

    /// The custom critter if one is installed and valid, else the built-in one.
    public static func load(customAt url: URL = customURL) -> CritterSprite {
        guard let data = try? Data(contentsOf: url), let sprite = try? decode(data) else { return .builtin }
        return sprite
    }

    public static func decode(_ data: Data) throws -> CritterSprite {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawPalette = root["palette"] as? [String: String],
              let rawStates = root["states"] as? [String: Any] else { throw LoadError.invalidJSON }

        var palette: [Character: RGBA] = [:]
        for (key, hex) in rawPalette {
            guard key.count == 1, let ch = key.first, !isTransparent(ch) else { throw LoadError.badPaletteKey(key) }
            guard let color = RGBA(hex: hex) else { throw LoadError.badColor(hex) }
            palette[ch] = color
        }

        var animations: [State: Animation] = [:]
        for (name, value) in rawStates {
            guard let state = State(rawValue: name) else { continue }   // ignore unknown states
            guard let obj = value as? [String: Any],
                  let frames = obj["frames"] as? [[String]], !frames.isEmpty else { throw LoadError.noFrames }
            let fps = (obj["fps"] as? NSNumber)?.doubleValue ?? 4
            for frame in frames {
                for row in frame {
                    for ch in row where !isTransparent(ch) && palette[ch] == nil {
                        throw LoadError.unknownPixel(ch)
                    }
                }
            }
            animations[state] = Animation(fps: min(max(fps, 0.5), 30), frames: frames)
        }
        guard !animations.isEmpty else { throw LoadError.noFrames }
        return CritterSprite(palette: palette, animations: animations)
    }
}

// MARK: - Built-in critter

extension CritterSprite {
    /// Nook's own critter: a round clay blob with an antenna that types on a little
    /// laptop, naps when nothing's running, and hops when a session finishes.
    public static let builtin: CritterSprite = {
        let palette: [Character: RGBA] = [
            "o": RGBA(hex: "#D97757")!,   // body
            "d": RGBA(hex: "#B85F42")!,   // shade
            "k": RGBA(hex: "#1A1A1A")!,   // eyes
            "a": RGBA(hex: "#FFD38A")!,   // antenna light
            "g": RGBA(hex: "#7A7A80")!,   // laptop
            "w": RGBA(hex: "#E8F4FF")!,   // screen glow / key flash
            "z": RGBA(hex: "#C9C9D1")!,   // snore
        ]

        let head = [
            "......a.....",
            "......o.....",
            "...oooooo...",
            "..oooooooo..",
        ]
        let eyesOpen = "..okooooko.."
        let eyesShut = "..odoooodo.."
        let body = [
            "..oooooooo..",
            "..dooooood..",
            "...dddddd...",
        ]
        let legs = "...o....o..."

        func blob(eyes: String, antenna: Character = "a") -> [String] {
            var rows = head + [eyes] + body + [legs]
            rows[0] = String(rows[0].map { $0 == "a" ? antenna : $0 })
            return rows
        }

        // Typing: a laptop's back in front of the body, arms tapping in turn.
        func typing(left: Bool, flash: Bool) -> [String] {
            [
                "......a.....",
                "......o.....",
                "...oooooo...",
                "..oooooooo..",
                "..okooooko..",
                left ? ".ooooooooo.." : "..ooooooooo.",
                left ? "..gwwwwwwg.." : "..gwwwwwwg..",
                flash ? "..gggggwgg.." : "..gggggggg..",
                "..gggggggg..",
            ]
        }

        let idle = Animation(fps: 3, frames: [
            blob(eyes: eyesOpen), blob(eyes: eyesOpen), blob(eyes: eyesOpen),
            blob(eyes: eyesOpen, antenna: "o"), blob(eyes: eyesOpen), blob(eyes: eyesShut),
        ])
        let typingAnim = Animation(fps: 6, frames: [
            typing(left: true, flash: false), typing(left: false, flash: true),
            typing(left: true, flash: true), typing(left: false, flash: false),
        ])
        let sleepBase = blob(eyes: eyesShut, antenna: "d")
        let sleeping = Animation(fps: 1.5, frames: [
            ["............", "............", "............"] + sleepBase,
            ["...........z", "............", "............"] + sleepBase,
            ["..........zz", "...........z", "............"] + sleepBase,
        ])
        let up = blob(eyes: eyesOpen) + ["............", "............"]
        let crouch = head + [eyesOpen] + ["..oooooooo..", "..dddddddd.."]
        let done = Animation(fps: 8, frames: [
            crouch, blob(eyes: eyesOpen), up, up, blob(eyes: eyesOpen), crouch, blob(eyes: eyesShut),
            blob(eyes: eyesOpen),
        ])

        return CritterSprite(palette: palette, animations: [
            .idle: idle, .typing: typingAnim, .sleeping: sleeping, .done: done,
        ])
    }()
}
