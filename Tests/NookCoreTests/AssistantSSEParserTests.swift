import Foundation
import Testing
@testable import NookCore

@Suite struct AssistantSSEParserTests {
    private func parseAll(_ bytes: [UInt8], splitAt cuts: [Int] = []) -> (events: [SSEEvent], done: Bool) {
        var p = SSEParser()
        var out: [SSEEvent] = []
        var start = 0
        for cut in cuts.sorted() + [bytes.count] where cut >= start {
            out += p.feed(bytes: bytes[start..<cut])
            start = cut
        }
        if let last = p.finish() { out.append(last) }
        return (out, p.isDone)
    }

    @Test func singleEvents() {
        let r = parseAll(Array("data: one\n\ndata: two\n\n".utf8))
        #expect(r.events.map(\.data) == ["one", "two"])
        #expect(!r.done)
    }

    @Test func multiLineDataJoinsWithNewline() {
        let r = parseAll(Array("data: first\ndata:second\ndata:  third\n\n".utf8))
        // Only one leading space is stripped.
        #expect(r.events.map(\.data) == ["first\nsecond\n third"])
    }

    @Test func commentsAndUnknownFieldsAreIgnored() {
        let r = parseAll(Array(": keep-alive\nretry: 1000\nfoo: bar\ndata: x\n\n:ping\n\n".utf8))
        #expect(r.events == [SSEEvent(data: "x")])
    }

    @Test func eventAndIDFields() {
        let r = parseAll(Array("event: response.output_text.delta\nid: 7\ndata: {}\n\ndata: y\n\n".utf8))
        #expect(r.events == [SSEEvent(event: "response.output_text.delta", data: "{}", id: "7"),
                             SSEEvent(data: "y", id: "7")]) // id persists, event name doesn't
    }

    @Test func doneSentinelStopsTheStream() {
        let r = parseAll(Array("data: a\n\ndata: [DONE]\n\ndata: after\n\n".utf8))
        #expect(r.events.map(\.data) == ["a"])
        #expect(r.done)
    }

    @Test func crlfAndBareCRLineEndings() {
        #expect(parseAll(Array("data: a\r\n\r\ndata: b\r\n\r\n".utf8)).events.map(\.data) == ["a", "b"])
        #expect(parseAll(Array("data: a\r\rdata: b\r\r".utf8)).events.map(\.data) == ["a", "b"])
    }

    @Test func crlfSplitBetweenChunksIsOneLineEnd() {
        let bytes = Array("data: a\r\n\r\ndata: b\r\n\r\n".utf8)
        for cut in 0...bytes.count {
            #expect(parseAll(bytes, splitAt: [cut]).events.map(\.data) == ["a", "b"], "cut at \(cut)")
        }
    }

    @Test func everySplitOfARealCaptureGivesTheSameEvents() throws {
        for name in ["grok-stream", "gemini-stream"] {
            let bytes = [UInt8](try fixture(name, "txt"))
            let whole = parseAll(bytes).events
            #expect(whole.count >= 3)
            for cut in stride(from: 0, through: bytes.count, by: 1) {
                #expect(parseAll(bytes, splitAt: [cut]).events == whole, "\(name) cut at \(cut)")
            }
            // And one byte at a time.
            #expect(parseAll(bytes, splitAt: Array(0..<bytes.count)).events == whole)
        }
    }

    @Test func multiByteCharacterSplitAcrossChunks() {
        let bytes = Array("data: café — ok\n\n".utf8)
        let e = bytes.firstIndex(of: 0xC3)! // first byte of "é"
        #expect(parseAll(bytes, splitAt: [e + 1]).events.map(\.data) == ["café — ok"])
    }

    @Test func finishFlushesAnUnterminatedEvent() {
        #expect(parseAll(Array("data: tail".utf8)).events.map(\.data) == ["tail"])
        #expect(parseAll(Array("data: tail\n".utf8)).events.map(\.data) == ["tail"])
    }

    @Test func leadingByteOrderMarkIsIgnored() {
        #expect(parseAll([0xEF, 0xBB, 0xBF] + Array("data: x\n\n".utf8)).events.map(\.data) == ["x"])
    }

    @Test func lineAPIMatchesByteAPI() {
        var p = SSEParser()
        var out: [SSEEvent] = []
        for line in ["event: e", "data: 1", "data: 2", "", ": c", "data: [DONE]", ""] {
            if let e = p.feed(line: line) { out.append(e) }
        }
        #expect(out == [SSEEvent(event: "e", data: "1\n2")])
        #expect(p.isDone)
    }

    @Test func emptyDataFieldStillDispatches() {
        #expect(parseAll(Array("data\n\n".utf8)).events == [SSEEvent(data: "")])
        #expect(parseAll(Array("event: x\n\n".utf8)).events.isEmpty)
    }
}
