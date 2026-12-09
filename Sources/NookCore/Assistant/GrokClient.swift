import Foundation

/// Streams answers from xAI's Grok.
///
/// Endpoint and model checked against the xAI docs on 2026-12-09:
/// - https://docs.grok.com/docs/guides/streaming-response (docs.x.ai redirects here): the
///   Responses API, `POST https://api.x.ai/v1/responses`, is "the preferred endpoint";
///   `/v1/chat/completions` is described as "a legacy endpoint". So this uses Responses
///   with `"stream": true`. Text arrives as `response.output_text.delta` events and
///   `response.completed` ends the stream (the API reference also mentions a final
///   `data: [DONE]`; both are handled).
/// - https://docs.grok.com/docs/api-reference: `input` (string or array of messages),
///   `instructions` ("an alternate way to specify the system prompt"), `store`
///   ("whether to store the input message(s) and model response"), `stream`.
/// - https://docs.grok.com/docs/models: `grok-4.20-0309-non-reasoning` is in the
///   lowest-priced tier and, being non-reasoning, starts speaking soonest, which is what a
///   voice answer wants.
///
/// The parser also understands legacy Chat Completions chunks
/// (`choices[0].delta.content`), so pointing `endpoint` at `/chat/completions` with a
/// matching body would still stream.
public struct GrokClient: ChatClient {
    public static let defaultModel = "grok-4.20-0309-non-reasoning"
    public static let endpoint = URL(string: "https://api.x.ai/v1/responses")!

    public let provider: AssistantProvider = .grok
    public let model: String
    private let apiKey: @Sendable () -> String?
    private let session: URLSession

    /// - Parameters:
    ///   - model: the model id (a user setting); blank means `defaultModel`.
    ///   - apiKey: read at request time, so a key saved in Settings applies immediately.
    ///     nil or blank means not connected.
    public init(model: String = GrokClient.defaultModel,
                apiKey: @escaping @Sendable () -> String?,
                session: URLSession = .shared) {
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        self.model = trimmed.isEmpty ? Self.defaultModel : trimmed
        self.apiKey = apiKey
        self.session = session
    }

    public func stream(_ messages: [ChatMessage], system: String?) -> AsyncThrowingStream<String, Error> {
        let key = apiKey()?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let model = self.model
        let session = self.session
        return AssistantHTTP.stream { continuation in
            guard !key.isEmpty else { throw AssistantError.notConnected(.grok) }
            let request = try Self.makeRequest(messages, system: system, model: model, apiKey: key)

            let span = Trace.span("assistant.request", attributes: ["provider": "grok"])
            var status: Int?
            do {
                let (bytes, code) = try await AssistantHTTP.open(request, session: session)
                status = code
                guard (200..<300).contains(code) else {
                    throw await AssistantHTTP.httpError(status: code, body: bytes)
                }
                try await AssistantHTTP.readEvents(bytes) { event in
                    switch try Self.parse(event) {
                    case .text(let t):
                        continuation.yield(t)
                        return true
                    case .ignore:
                        return true
                    case .done:
                        return false
                    }
                }
                span.end(status.map { ["http.status_code": .int($0)] } ?? [:])
            } catch {
                span.end(status.map { ["http.status_code": .int($0)] } ?? [:], error: AssistantHTTP.spanError(error))
                throw error
            }
        }
    }

    // MARK: Request

    struct InputMessage: Encodable, Equatable {
        var role: String
        var content: String
    }

    struct RequestBody: Encodable {
        var model: String
        var input: [InputMessage]
        var instructions: String?
        var stream = true
        /// Conversations stay on this Mac; don't keep them on xAI's side for retrieval.
        var store = false
    }

    static func makeRequest(_ messages: [ChatMessage], system: String?, model: String, apiKey: String) throws -> URLRequest {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.httpBody = try requestBody(messages, system: system, model: model)
        return request
    }

    static func requestBody(_ messages: [ChatMessage], system: String?, model: String) throws -> Data {
        let body = RequestBody(
            model: model,
            input: messages.map { InputMessage(role: $0.role == .user ? "user" : "assistant", content: $0.text) },
            instructions: system.flatMap { $0.isEmpty ? nil : $0 }
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(body)
    }

    // MARK: Response

    enum Delta: Equatable {
        case text(String)
        case ignore
        case done
    }

    /// Interpret one stream event. Throws for failures the provider reports mid-stream.
    static func parse(_ event: SSEEvent) throws -> Delta {
        let obj = try AssistantHTTP.json(event)
        let type = (obj["type"] as? String) ?? event.event ?? ""

        switch type {
        case "response.output_text.delta":
            guard let delta = obj["delta"] as? String else { return .ignore }
            return delta.isEmpty ? .ignore : .text(delta)
        case "response.refusal.done":
            throw AssistantError.refused(reason: nonEmpty(obj["refusal"] as? String))
        case "response.completed":
            return .done
        case "response.incomplete":
            let response = obj["response"] as? [String: Any]
            let reason = (response?["incomplete_details"] as? [String: Any])?["reason"] as? String
            if reason == "content_filter" { throw AssistantError.refused(reason: nil) }
            return .done // e.g. max_output_tokens: what arrived is the answer
        case "response.failed":
            let response = obj["response"] as? [String: Any]
            let message = (response?["error"] as? [String: Any])?["message"] as? String
            throw AssistantError.badResponse(nonEmpty(message) ?? "the response failed")
        case "error":
            let message = (obj["message"] as? String) ?? ((obj["error"] as? [String: Any])?["message"] as? String)
            throw AssistantError.badResponse(nonEmpty(message) ?? "stream error")
        default:
            break
        }

        // Legacy Chat Completions chunk.
        if let choices = obj["choices"] as? [[String: Any]], let first = choices.first {
            if (first["finish_reason"] as? String) == "content_filter" {
                throw AssistantError.refused(reason: nil)
            }
            if let delta = first["delta"] as? [String: Any] {
                if let refusal = nonEmpty(delta["refusal"] as? String) {
                    throw AssistantError.refused(reason: refusal)
                }
                if let text = delta["content"] as? String, !text.isEmpty { return .text(text) }
            }
            return .ignore
        }
        return .ignore
    }

    private static func nonEmpty(_ s: String?) -> String? {
        guard let s, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return s
    }
}
