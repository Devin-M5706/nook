import Foundation
import Testing
@testable import NookCore

struct TraceTests {
    @Test func childSpanSharesTraceAndPointsAtParent() {
        let parent = Trace.span("test.parent")
        let child = Trace.span("test.child", parent: parent)
        #expect(child.traceID == parent.traceID)
        #expect(child.parentID == parent.spanID)
        #expect(parent.parentID == nil)
        #expect(parent.traceID.count == 32)
        #expect(parent.spanID.count == 16)
        child.end()
        parent.end()
    }

    @Test func separateSpansGetSeparateTraces() {
        let a = Trace.span("test.a")
        let b = Trace.span("test.b")
        #expect(a.traceID != b.traceID)
        a.end(); b.end()
    }

    #if DEBUG
    @Test func exporterOnlyAcceptsLoopback() {
        #expect(OTLPExporter.endpoint(from: "http://localhost:4318") != nil)
        #expect(OTLPExporter.endpoint(from: "http://127.0.0.1:4318") != nil)
        #expect(OTLPExporter.endpoint(from: "http://[::1]:4318") != nil)
        #expect(OTLPExporter.endpoint(from: "https://trace.agent.datadoghq.com") == nil)
        #expect(OTLPExporter.endpoint(from: "http://localhost.evil.com:4318") == nil)
        #expect(OTLPExporter.endpoint(from: "http://192.0.2.5:4318") == nil)
        #expect(OTLPExporter.endpoint(from: "file:///tmp/x") == nil)
        #expect(OTLPExporter.endpoint(from: "localhost:4318") == nil)
    }

    @Test func attributesEncodeAsOTLPJSON() throws {
        let encoded = OTLPExporter.attributes(["b": 2, "a": "x", "c": true, "d": 1.5])
        #expect(encoded.map { $0["key"] as? String } == ["a", "b", "c", "d"])
        #expect((encoded[1]["value"] as? [String: Any])?["intValue"] as? String == "2")
        #expect((encoded[0]["value"] as? [String: Any])?["stringValue"] as? String == "x")
        #expect((encoded[2]["value"] as? [String: Any])?["boolValue"] as? Bool == true)
        _ = try JSONSerialization.data(withJSONObject: encoded)
    }

    @Test func nanosAreDecimalStrings() {
        #expect(OTLPExporter.nanos(Date(timeIntervalSince1970: 1.5)) == "1500000000")
    }
    #endif
}
