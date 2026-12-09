import Foundation
@testable import NookCore

/// Serves canned HTTP responses to a URLSession and records every request it saw.
/// One global handler, so every test using it lives in the `.serialized`
/// `AssistantNetworkTests` suite.
final class StubURLProtocol: URLProtocol {
    struct Reply {
        var status: Int
        /// Body, delivered as separate chunks to exercise incremental parsing.
        var chunks: [Data]
        var headers: [String: String] = ["Content-Type": "text/event-stream"]

        static func body(_ status: Int, _ data: Data, chunkSize: Int = 0,
                         contentType: String = "text/event-stream") -> Reply {
            var chunks: [Data] = []
            if chunkSize > 0 {
                var i = 0
                while i < data.count {
                    chunks.append(data.subdata(in: i..<min(data.count, i + chunkSize)))
                    i += chunkSize
                }
            } else {
                chunks = [data]
            }
            return Reply(status: status, chunks: chunks, headers: ["Content-Type": contentType])
        }
    }

    struct Seen {
        var request: URLRequest
        var body: Data
        var json: [String: Any]? { try? JSONSerialization.jsonObject(with: body) as? [String: Any] }
        var form: [String: String] {
            var out: [String: String] = [:]
            for pair in String(decoding: body, as: UTF8.self).split(separator: "&") {
                let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
                out[kv[0]] = kv.count > 1 ? kv[1].removingPercentEncoding : ""
            }
            return out
        }
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var handler: ((URLRequest) -> Reply)?
    nonisolated(unsafe) private static var seen: [Seen] = []

    static func install(_ handler: @escaping (URLRequest) -> Reply) {
        lock.withLock {
            self.handler = handler
            self.seen = []
        }
    }

    static var requests: [Seen] { lock.withLock { seen } }

    static func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        return URLSession(configuration: config)
    }

    override class func canInit(with _: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var body = request.httpBody ?? Data()
        if body.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            var buf = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let n = stream.read(&buf, maxLength: buf.count)
                if n <= 0 { break }
                body.append(buf, count: n)
            }
            stream.close()
        }
        let reply: Reply? = Self.lock.withLock {
            Self.seen.append(Seen(request: request, body: body))
            return Self.handler?(request)
        }
        guard let reply else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.status,
                                       httpVersion: "HTTP/1.1", headerFields: reply.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        for chunk in reply.chunks { client?.urlProtocol(self, didLoad: chunk) }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {
        // Nothing to cancel: startLoading answers synchronously.
    }
}

func fixture(_ name: String, _ ext: String) throws -> Data {
    guard let url = Bundle.module.url(forResource: name, withExtension: ext, subdirectory: "Fixtures/assistant") else {
        throw CocoaError(.fileNoSuchFile)
    }
    return try Data(contentsOf: url)
}

/// Drain a chat stream: everything it yielded, and the error it ended with.
func collect(_ stream: AsyncThrowingStream<String, Error>) async -> (text: String, fragments: [String], error: AssistantError?) {
    var fragments: [String] = []
    do {
        for try await f in stream { fragments.append(f) }
        return (fragments.joined(), fragments, nil)
    } catch {
        return (fragments.joined(), fragments, error as? AssistantError ?? .badResponse("\(error)"))
    }
}

/// Counts token requests for `GeminiClient`.
final class TokenSource: @unchecked Sendable {
    private let lock = NSLock()
    private var calls: [Bool] = []
    private let tokens: [String]
    private let error: AssistantError?

    init(_ tokens: [String], error: AssistantError? = nil) {
        self.tokens = tokens
        self.error = error
    }

    var forced: [Bool] { lock.withLock { calls } }

    func next(_ force: Bool) throws -> String {
        try lock.withLock {
            calls.append(force)
            if let error { throw error }
            return tokens[min(calls.count - 1, tokens.count - 1)]
        }
    }
}
