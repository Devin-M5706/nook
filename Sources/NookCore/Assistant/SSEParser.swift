import Foundation

/// One Server-Sent Event: the joined `data:` lines plus the optional `event:` / `id:` fields.
public struct SSEEvent: Equatable, Sendable {
    public var event: String?
    public var data: String
    public var id: String?

    public init(event: String? = nil, data: String, id: String? = nil) {
        self.event = event
        self.data = data
        self.id = id
    }
}

/// Incremental Server-Sent Events parser (WHATWG HTML, "Parsing an event stream").
///
/// Feed it raw bytes or text chunks in whatever pieces the network delivers; it buffers a
/// partial line until its terminator arrives, so a chunk boundary can fall anywhere (even
/// inside a multi-byte UTF-8 character when fed bytes). Lines end in LF, CRLF or CR.
///
/// Feed bytes, not `URLSession.AsyncBytes.lines`: that sequence drops empty lines, and an
/// empty line is what ends an event. `feed(line:)` exists for line-oriented sources that
/// keep blank lines.
///
/// A `data: [DONE]` event (OpenAI-style terminator) is swallowed and sets `isDone`.
public struct SSEParser: Sendable {
    public static let doneSentinel = "[DONE]"

    /// True once a `[DONE]` event arrived. Later input is ignored.
    public private(set) var isDone = false

    private var lineBuffer: [UInt8] = []
    private var lastWasCR = false
    private var sawFirstLine = false
    private var dataLines: [String] = []
    private var hasData = false
    private var eventName: String?
    private var lastID: String?

    public init() {}

    // MARK: Input

    /// Feed one byte. Returns an event when this byte completes one.
    public mutating func feed(byte: UInt8) -> SSEEvent? {
        guard !isDone else { return nil }
        switch byte {
        case 0x0A: // LF
            if lastWasCR {
                lastWasCR = false
                return nil // second half of CRLF; the CR already ended the line
            }
            return endLine()
        case 0x0D: // CR
            lastWasCR = true
            return endLine()
        default:
            lastWasCR = false
            lineBuffer.append(byte)
            return nil
        }
    }

    /// Feed a run of bytes (a network chunk). Returns every event it completed, in order.
    public mutating func feed<S: Sequence>(bytes: S) -> [SSEEvent] where S.Element == UInt8 {
        var out: [SSEEvent] = []
        for b in bytes {
            if let e = feed(byte: b) { out.append(e) }
        }
        return out
    }

    /// Feed a text chunk.
    public mutating func feed(chunk: String) -> [SSEEvent] {
        feed(bytes: chunk.utf8)
    }

    /// Feed one complete line (without its terminator). An empty line ends the event.
    public mutating func feed(line: String) -> SSEEvent? {
        guard !isDone else { return nil }
        return process(line: line)
    }

    /// End of stream: flush a final unterminated line and any event still being built.
    /// (The spec discards an unterminated event; servers that omit the final blank line
    /// exist, so it is kept.)
    public mutating func finish() -> SSEEvent? {
        guard !isDone else { return nil }
        if !lineBuffer.isEmpty {
            if let e = endLine() { return e }
        }
        return dispatch()
    }

    // MARK: Lines

    private mutating func endLine() -> SSEEvent? {
        var bytes = lineBuffer
        lineBuffer.removeAll(keepingCapacity: true)
        // Strip a UTF-8 byte order mark at the very start of the stream.
        if !sawFirstLine {
            sawFirstLine = true
            if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { bytes.removeFirst(3) }
        }
        return process(line: String(decoding: bytes, as: UTF8.self))
    }

    private mutating func process(line: String) -> SSEEvent? {
        if line.isEmpty { return dispatch() }
        if line.hasPrefix(":") { return nil } // comment / keep-alive

        let field: Substring
        var value: Substring
        if let colon = line.firstIndex(of: ":") {
            field = line[..<colon]
            value = line[line.index(after: colon)...]
            if value.hasPrefix(" ") { value = value.dropFirst() }
        } else {
            field = Substring(line)
            value = ""
        }

        switch field {
        case "data":
            dataLines.append(String(value))
            hasData = true
        case "event":
            eventName = String(value)
        case "id":
            if !value.contains("\0") { lastID = String(value) }
        default:
            break // "retry" and unknown fields are ignored
        }
        return nil
    }

    private mutating func dispatch() -> SSEEvent? {
        defer {
            dataLines.removeAll()
            hasData = false
            eventName = nil
        }
        guard hasData else { return nil }
        let data = dataLines.joined(separator: "\n")
        if data == Self.doneSentinel {
            isDone = true
            return nil
        }
        return SSEEvent(event: eventName.flatMap { $0.isEmpty ? nil : $0 }, data: data, id: lastID)
    }
}
