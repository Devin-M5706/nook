import Foundation
import Testing
@testable import NookCore

@Suite struct CritterSpriteTests {
    @Test func builtinHasEveryStateAndKnownPixels() {
        let s = CritterSprite.builtin
        for state in CritterSprite.State.allCases {
            let anim = s.animation(state)
            #expect(!anim.frames.isEmpty)
            for frame in anim.frames {
                for row in frame {
                    for ch in row where !CritterSprite.isTransparent(ch) {
                        #expect(s.palette[ch] != nil, "unknown pixel \(ch) in \(state)")
                    }
                }
            }
        }
        #expect(s.width > 0 && s.height > 0)
    }

    @Test func decodesCustomSpriteAndBoxesToLargestFrame() throws {
        let json = """
        { "palette": { "o": "#D97757", "k": "#00000080" },
          "states": { "idle": { "fps": 3, "frames": [["oo", "ok"]] },
                      "typing": { "frames": [["ooo", "oko", "o.o"]] },
                      "flying": { "frames": [["o"]] } } }
        """
        let s = try CritterSprite.decode(Data(json.utf8))
        #expect(s.width == 3 && s.height == 3)
        #expect(s.animation(.typing).fps == 4)              // default
        #expect(s.animation(.sleeping) == s.animation(.idle)) // fallback
        #expect(s.palette["k"]?.a == Double(0x80) / 255)
    }

    @Test func rejectsUnknownPixelsAndBadColours() {
        let unknown = ##"{"palette":{"o":"#fff000"},"states":{"idle":{"frames":[["ox"]]}}}"##
        #expect(throws: CritterSprite.LoadError.unknownPixel("x")) { try CritterSprite.decode(Data(unknown.utf8)) }
        let badColor = ##"{"palette":{"o":"red"},"states":{"idle":{"frames":[["o"]]}}}"##
        #expect(throws: CritterSprite.LoadError.badColor("red")) { try CritterSprite.decode(Data(badColor.utf8)) }
        #expect(throws: CritterSprite.LoadError.invalidJSON) { try CritterSprite.decode(Data("nope".utf8)) }
    }

    @Test func missingOrBrokenCustomFileFallsBackToBuiltin() {
        let missing = URL(fileURLWithPath: "/nonexistent/critter.json")
        #expect(CritterSprite.load(customAt: missing) == .builtin)
    }
}

@Suite struct CritterGIFTests {
    @Test func darkGreysAreBackgroundButColoursAndLightGreysAreNot() {
        #expect(CritterGIF.isBackground(r: 0x0d, g: 0x0d, b: 0x0d))
        #expect(CritterGIF.isBackground(r: 0x4b, g: 0x4b, b: 0x4b))
        #expect(!CritterGIF.isBackground(r: 0xda, g: 0x7f, b: 0x5c))   // clay body
        #expect(!CritterGIF.isBackground(r: 0x8e, g: 0x8e, b: 0x93))   // laptop grey
        #expect(!CritterGIF.isBackground(r: 0x40, g: 0x10, b: 0x10))   // dark but coloured
    }

    @Test func missingFileLoadsNothing() {
        #expect(CritterGIF.load(from: URL(fileURLWithPath: "/nonexistent/critter.gif")) == nil)
    }
}
