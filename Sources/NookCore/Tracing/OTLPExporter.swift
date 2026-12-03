#if DEBUG
import Foundation
import os

/// Debug builds only: batches spans and logs and posts them as OTLP/HTTP JSON to an agent
/// on this Mac (the Datadog Agent's OTLP receiver, an OpenTelemetry Collector, ...).
///
/// Off unless an endpoint is configured, and refuses anything but a loopback host, so a
/// debug build can't send data off the machine by itself:
///
///     NOOK_OTLP_ENDPOINT=http://localhost:4318 .build/debug/Nook
///     defaults write io.github.devin-m5706.nook NookOTLPEndpoint http://localhost:4318
final class OTLPExporter: @unchecked Sendable {
    /// nil when export is off.
    static let shared: OTLPExporter? = {
        let raw = ProcessInfo.processInfo.environment["NOOK_OTLP_ENDPOINT"]
            ?? UserDefaults.standard.string(forKey: "NookOTLPEndpoint")
        guard let raw, !raw.isEmpty else { return nil }
        guard let base = endpoint(from: raw) else {
            Logger(subsystem: Trace.subsystem, category: "trace")
                .error("OTLP export off: \(raw, privacy: .public) is not an http URL on localhost")
            return nil
        }
        Logger(subsystem: Trace.subsystem, category: "trace")
            .notice("OTLP export on: \(base.absoluteString, privacy: .public)")
        return OTLPExporter(base: base)
    }()

    /// Accepts only http(s) URLs whose host is loopback.
    static func endpoint(from raw: String) -> URL? {
        guard let url = URL(string: raw), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", let host = url.host?.lowercased()
        else { return nil }
        let loopback = ["localhost", "127.0.0.1", "::1", "[::1]"]
        return loopback.contains(host) ? url : nil
    }

    static let flushInterval: TimeInterval = 2
    static let maxBatch = 200
    /// Dropped beyond this while the agent is unreachable, so memory stays flat.
    static let maxQueued = 2_000

    private let base: URL
    private let queue = DispatchQueue(label: "io.github.devin-m5706.nook.otlp", qos: .utility)
    private let session: URLSession
    private let resource: [String: Any]
    /// Only touched on `queue`.
    private var spans: [[String: Any]] = []
    private var logs: [[String: Any]] = []
    private var timer: DispatchSourceTimer?

    init(base: URL) {
        self.base = base
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 5
        config.waitsForConnectivity = false
        self.session = URLSession(configuration: config)
        let info = Bundle.main.infoDictionary
        self.resource = ["attributes": Self.attributes([
            "service.name": "nook",
            "service.version": .string(info?["CFBundleShortVersionString"] as? String ?? "dev"),
            "deployment.environment": "dev",
            "host.arch": .string(Self.arch),
        ])]
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + Self.flushInterval, repeating: Self.flushInterval)
        t.setEventHandler { [weak self] in self?.flush() }
        t.resume()
        timer = t
    }

    // MARK: Recording

    func record(span: Span, end: Date, error: String?, extra: [String: TraceValue]) {
        var attrs = span.attributes
        for (k, v) in extra { attrs[k] = v }
        var item: [String: Any] = [
            "traceId": span.traceID,
            "spanId": span.spanID,
            "name": span.name.description,
            "kind": 1, // SPAN_KIND_INTERNAL
            "startTimeUnixNano": Self.nanos(span.start),
            "endTimeUnixNano": Self.nanos(end),
            "attributes": Self.attributes(attrs),
            "status": error.map { ["code": 2, "message": $0] } ?? ["code": 1],
        ]
        if let parent = span.parentID { item["parentSpanId"] = parent }
        queue.async { [self] in enqueue(&spans, item) }
    }

    func record(log message: String, level: TraceLog.Level, category: String,
                attributes: [String: TraceValue], span: Span?, at time: Date) {
        var attrs = attributes
        attrs["logger.name"] = .string(category)
        var item: [String: Any] = [
            "timeUnixNano": Self.nanos(time),
            "severityNumber": Self.severity(level).number,
            "severityText": Self.severity(level).text,
            "body": ["stringValue": message],
            "attributes": Self.attributes(attrs),
        ]
        if let span {
            item["traceId"] = span.traceID
            item["spanId"] = span.spanID
        }
        queue.async { [self] in enqueue(&logs, item) }
    }

    private func enqueue(_ buffer: inout [[String: Any]], _ item: [String: Any]) {
        if buffer.count >= Self.maxQueued { buffer.removeFirst() }
        buffer.append(item)
        if buffer.count >= Self.maxBatch { flush() }
    }

    // MARK: Sending

    /// Runs on `queue`.
    private func flush() {
        if !spans.isEmpty {
            let batch = Array(spans.prefix(Self.maxBatch))
            spans.removeFirst(batch.count)
            post("v1/traces", ["resourceSpans": [[
                "resource": resource,
                "scopeSpans": [["scope": ["name": "nook"], "spans": batch]],
            ]]])
        }
        if !logs.isEmpty {
            let batch = Array(logs.prefix(Self.maxBatch))
            logs.removeFirst(batch.count)
            post("v1/logs", ["resourceLogs": [[
                "resource": resource,
                "scopeLogs": [["scope": ["name": "nook"], "logRecords": batch]],
            ]]])
        }
    }

    private var reportedFailure = false

    private func post(_ path: String, _ body: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: body) else { return }
        var request = URLRequest(url: base.appendingPathComponent(path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = data
        session.dataTask(with: request) { [weak self] _, response, error in
            guard let self else { return }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let ok = error == nil && (200..<300).contains(status)
            self.queue.async {
                // Say so once per outage, not once per batch.
                if !ok && !self.reportedFailure {
                    Logger(subsystem: Trace.subsystem, category: "trace").error(
                        "OTLP export to \(self.base.absoluteString, privacy: .public) failed (status \(status)): is the agent running with OTLP on?")
                }
                self.reportedFailure = !ok
            }
        }.resume()
    }

    // MARK: Encoding

    static func attributes(_ values: [String: TraceValue]) -> [[String: Any]] {
        values.sorted { $0.key < $1.key }.map { key, value in
            let v: [String: Any]
            switch value {
            case .string(let s): v = ["stringValue": s]
            case .int(let i): v = ["intValue": String(i)] // int64 is a string in OTLP/JSON
            case .double(let d): v = ["doubleValue": d]
            case .bool(let b): v = ["boolValue": b]
            }
            return ["key": key, "value": v]
        }
    }

    static func nanos(_ date: Date) -> String {
        String(UInt64(max(0, date.timeIntervalSince1970) * 1_000_000_000))
    }

    static func severity(_ level: TraceLog.Level) -> (number: Int, text: String) {
        switch level {
        case .debug: return (5, "DEBUG")
        case .info: return (9, "INFO")
        case .notice: return (10, "INFO")
        case .error: return (17, "ERROR")
        }
    }

    private static var arch: String {
        #if arch(arm64)
        return "arm64"
        #else
        return "x86_64"
        #endif
    }
}
#endif
