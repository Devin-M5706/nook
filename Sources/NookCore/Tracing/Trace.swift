import Foundation
import os

/// Runtime logs and timed spans.
///
/// Every build writes to Apple's unified log and signposts: read them with Console.app,
/// `log stream --predicate 'subsystem == "io.github.devin-m5706.nook"'`, or Instruments
/// (os_signpost). Nothing leaves the Mac.
///
/// Debug builds (`swift build`, `./scripts/bundle.sh debug`) can also export the same
/// spans and logs over OTLP to an agent on this Mac, such as the Datadog Agent. That is
/// off unless `NOOK_OTLP_ENDPOINT` (or the `NookOTLPEndpoint` default) names a loopback
/// address. Release builds don't contain the exporter at all. See docs/tracing.md.
public enum Trace {
    public static let subsystem = "io.github.devin-m5706.nook"

    private static let signposter = OSSignposter(subsystem: subsystem, category: .pointsOfInterest)

    /// Start a timed span. End it with `Span.end(error:)`. `name` is a literal so it can
    /// double as the signpost name, e.g. "spotify.read".
    public static func span(_ name: StaticString, attributes: [String: TraceValue] = [:],
                            parent: Span? = nil) -> Span {
        let id = signposter.makeSignpostID()
        let state = signposter.beginInterval(name, id: id)
        return Span(name: name, state: state, attributes: attributes, parent: parent)
    }

    /// Time `body` as one span.
    @discardableResult
    public static func measure<T>(_ name: StaticString, attributes: [String: TraceValue] = [:],
                                  _ body: () throws -> T) rethrows -> T {
        let s = Trace.span(name, attributes: attributes)
        defer { s.end() }
        return try body()
    }

    /// A one-off moment worth seeing on the timeline (a device connecting, say).
    public static func event(_ name: StaticString) {
        signposter.emitEvent(name)
    }

    fileprivate static func finish(_ span: Span, end: Date, error: String?, extra: [String: TraceValue]) {
        signposter.endInterval(span.name, span.state)
        #if DEBUG
        OTLPExporter.shared?.record(span: span, end: end, error: error, extra: extra)
        #endif
    }
}

/// A value attached to a span or log. Keep these free of personal data (no device
/// names, track titles, file paths): they can be exported in debug builds.
public enum TraceValue: Sendable, Equatable {
    case string(String)
    case int(Int)
    case double(Double)
    case bool(Bool)
}

extension TraceValue: ExpressibleByStringLiteral, ExpressibleByIntegerLiteral,
                      ExpressibleByBooleanLiteral, ExpressibleByFloatLiteral {
    public init(stringLiteral value: String) { self = .string(value) }
    public init(integerLiteral value: Int) { self = .int(value) }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    public init(floatLiteral value: Double) { self = .double(value) }
}

/// One timed operation. Cheap to create; end it exactly once.
public struct Span: @unchecked Sendable {
    public let name: StaticString
    let state: OSSignpostIntervalState
    public let attributes: [String: TraceValue]
    public let traceID: String
    public let spanID: String
    public let parentID: String?
    public let start: Date

    init(name: StaticString, state: OSSignpostIntervalState, attributes: [String: TraceValue], parent: Span?) {
        self.name = name
        self.state = state
        self.attributes = attributes
        self.traceID = parent?.traceID ?? Self.randomHex(bytes: 16)
        self.spanID = Self.randomHex(bytes: 8)
        self.parentID = parent?.spanID
        self.start = Date()
    }

    /// Close the span. `error` marks it failed; `extra` adds attributes known only at the end.
    public func end(_ extra: [String: TraceValue] = [:], error: String? = nil) {
        Trace.finish(self, end: Date(), error: error, extra: extra)
    }

    static func randomHex(bytes: Int) -> String {
        var g = SystemRandomNumberGenerator()
        return (0..<bytes).map { _ in String(format: "%02x", UInt8.random(in: 0...255, using: &g)) }.joined()
    }
}

/// A logger that writes to the unified log and, in debug builds with export on, to OTLP.
///
/// Messages are logged as public, so build them only from non-personal values: counts,
/// codes, kinds, never names or paths. Use a plain `Logger` for anything else.
public struct TraceLog: Sendable {
    public enum Level: Int, Sendable {
        case debug, info, notice, error

        var osType: OSLogType {
            switch self {
            case .debug: return .debug
            case .info: return .info
            case .notice: return .default
            case .error: return .error
            }
        }
    }

    public let category: String
    private let logger: Logger

    public init(category: String) {
        self.category = category
        self.logger = Logger(subsystem: Trace.subsystem, category: category)
    }

    public func debug(_ message: String, _ attributes: [String: TraceValue] = [:], span: Span? = nil) {
        write(.debug, message, attributes, span)
    }
    public func info(_ message: String, _ attributes: [String: TraceValue] = [:], span: Span? = nil) {
        write(.info, message, attributes, span)
    }
    public func notice(_ message: String, _ attributes: [String: TraceValue] = [:], span: Span? = nil) {
        write(.notice, message, attributes, span)
    }
    public func error(_ message: String, _ attributes: [String: TraceValue] = [:], span: Span? = nil) {
        write(.error, message, attributes, span)
    }

    private func write(_ level: Level, _ message: String, _ attributes: [String: TraceValue], _ span: Span?) {
        logger.log(level: level.osType, "\(message, privacy: .public)")
        #if DEBUG
        OTLPExporter.shared?.record(log: message, level: level, category: category,
                                    attributes: attributes, span: span, at: Date())
        #endif
    }
}
