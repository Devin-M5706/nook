import Foundation

/// Plumbing shared by the chat clients: open a streaming request, turn a non-2xx response
/// into `AssistantError.http` with the provider's own message, feed the body through
/// `SSEParser`, and map transport errors.
///
/// Nothing here logs or traces request or response content.
enum AssistantHTTP {
    /// How much of an error body to read when looking for the provider's message.
    static let maxErrorBody = 64 * 1024

    /// Send `request` and return the open body stream with its status code. Non-2xx
    /// statuses are returned, not thrown, so callers can decide (e.g. retry a 401).
    static func open(_ request: URLRequest, session: URLSession) async throws -> (URLSession.AsyncBytes, Int) {
        do {
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw AssistantError.badResponse("not an HTTP response")
            }
            return (bytes, http.statusCode)
        } catch {
            throw map(error)
        }
    }

    /// Read (a bounded amount of) an error body and build the `.http` error.
    static func httpError(status: Int, body: URLSession.AsyncBytes) async -> AssistantError {
        var data = Data()
        do {
            for try await b in body {
                data.append(b)
                if data.count >= maxErrorBody { break }
            }
        } catch {
            // The body is only for a nicer message; report the status with what arrived.
        }
        return .http(status: status, message: errorMessage(from: data))
    }

    /// The provider's error text from a JSON error body, if there is one. Understands
    /// `{"error": {"message": …}}` (Google, OpenAI-style), `{"error": "…"}` (xAI) and
    /// `{"message": …}`. A non-JSON body (an HTML error page, say) gives nil rather than
    /// dumping markup into the UI.
    static func errorMessage(from data: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) else { return nil }
        // Google sometimes wraps the error in a one-element array.
        let root = (obj as? [[String: Any]])?.first ?? (obj as? [String: Any])
        guard let root else { return nil }
        var message: String?
        if let err = root["error"] as? [String: Any] {
            message = err["message"] as? String
        } else if let err = root["error"] as? String {
            message = err
        }
        if message == nil { message = root["message"] as? String }
        guard let text = message?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text.count > 300 ? String(text.prefix(300)) + "…" : text
    }

    /// Feed the body through an SSE parser, handing each event to `handle`. `handle`
    /// returns false to stop early (the provider said the answer is complete).
    static func readEvents(_ bytes: URLSession.AsyncBytes,
                           _ handle: (SSEEvent) throws -> Bool) async throws {
        var parser = SSEParser()
        do {
            for try await b in bytes {
                if let event = parser.feed(byte: b), try !handle(event) { return }
                if parser.isDone { return }
            }
        } catch {
            throw map(error)
        }
        if let event = parser.finish() { _ = try handle(event) }
    }

    /// Transport errors in the shared vocabulary.
    static func map(_ error: Error) -> AssistantError {
        if let e = error as? AssistantError { return e }
        if error is CancellationError { return .cancelled }
        if let e = error as? URLError {
            if e.code == .cancelled { return .cancelled }
            return .network(e.localizedDescription)
        }
        return .network((error as NSError).localizedDescription)
    }

    /// Parse an event's data as a JSON object.
    static func json(_ event: SSEEvent) throws -> [String: Any] {
        guard let data = event.data.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { throw AssistantError.badResponse("unreadable stream event") }
        return obj
    }

    /// Wrap a producer in the `AsyncThrowingStream` shape `ChatClient` returns. Cancelling
    /// the consumer cancels the producer task; every thrown error ends up as an
    /// `AssistantError`.
    static func stream(_ body: @escaping @Sendable (AsyncThrowingStream<String, Error>.Continuation) async throws -> Void)
        -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await body(continuation)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: map(error))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Error text for a span: a category, never content.
    static func spanError(_ error: Error) -> String {
        switch map(error) {
        case .notConnected: return "not_connected"
        case .signInNotConfigured: return "not_configured"
        case .signInExpired: return "sign_in_expired"
        case .http(let status, _): return "HTTP \(status)"
        case .refused: return "refused"
        case .badResponse: return "bad_response"
        case .network: return "network"
        case .cancelled: return "cancelled"
        }
    }
}
