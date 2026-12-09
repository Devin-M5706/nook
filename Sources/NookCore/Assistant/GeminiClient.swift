import Foundation

/// Streams answers from Google's Gemini API, authorised with the user's OAuth access token
/// (see `GoogleSignIn`), not an API key.
///
/// Checked on 2026-12-09:
/// - https://ai.google.dev/api/generate-content (now aistudio.google.com/api-reference/
///   generate-content): `POST /v1beta/models/{model}:streamGenerateContent`; `Content.role`
///   "must be either 'user' or 'model'"; `promptFeedback.blockReason` set means "the prompt
///   was blocked and no candidates are returned"; candidate `finishReason` includes
///   SAFETY, RECITATION, BLOCKLIST, PROHIBITED_CONTENT, SPII.
///   `?alt=sse` makes the stream Server-Sent Events, one `GenerateContentResponse` per event.
/// - https://ai.google.dev/gemini-api/docs/oauth (now aistudio.google.com/docs/oauth): the
///   REST example sends `Authorization: Bearer <token>` and `x-goog-user-project: <project>`.
/// - https://ai.google.dev/gemini-api/docs/models (now aistudio.google.com/docs/models):
///   `gemini-3.5-flash-lite` is stable and described as the fastest, most cost-effective
///   3.5 model; deprecated 2.5 Flash requests are routed to it.
public struct GeminiClient: ChatClient {
    public static let defaultModel = "gemini-3.5-flash-lite"
    public static let baseURL = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/")!

    /// Returns a current access token. `forceRefresh` is true after the API rejected the
    /// previous one with 401. Throw `AssistantError.notConnected(.gemini)` when not signed
    /// in and `.signInExpired(.gemini)` when the refresh token is dead.
    public typealias TokenProvider = @Sendable (_ forceRefresh: Bool) async throws -> String

    public let provider: AssistantProvider = .gemini
    public let model: String
    public let quotaProject: String?
    private let accessToken: TokenProvider
    private let session: URLSession

    /// - Parameters:
    ///   - model: the model id (a user setting); blank means `defaultModel`.
    ///   - quotaProject: Google Cloud project billed for the call (`x-goog-user-project`).
    ///     Blank or nil sends no header.
    ///   - accessToken: usually `GoogleSignIn.accessToken(forceRefresh:)`.
    public init(model: String = GeminiClient.defaultModel,
                quotaProject: String? = nil,
                session: URLSession = .shared,
                accessToken: @escaping TokenProvider) {
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        self.model = trimmed.isEmpty ? Self.defaultModel : trimmed
        let project = quotaProject?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.quotaProject = project.isEmpty ? nil : project
        self.accessToken = accessToken
        self.session = session
    }

    public func stream(_ messages: [ChatMessage], system: String?) -> AsyncThrowingStream<String, Error> {
        let model = self.model
        let project = self.quotaProject
        let session = self.session
        let accessToken = self.accessToken
        return AssistantHTTP.stream { continuation in
            let body = try Self.requestBody(messages, system: system)

            func token(_ force: Bool) async throws -> String {
                let t = try await accessToken(force).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !t.isEmpty else { throw AssistantError.notConnected(.gemini) }
                return t
            }
            // Resolve the token before the span: no sign-in means no request at all.
            var current = try await token(false)

            let span = Trace.span("assistant.request", attributes: ["provider": "gemini"])
            var status: Int?
            do {
                var retried = false
                while true {
                    let request = Self.makeRequest(model: model, body: body, accessToken: current, quotaProject: project)
                    let (bytes, code) = try await AssistantHTTP.open(request, session: session)
                    status = code
                    if code == 401 {
                        guard !retried else { throw AssistantError.signInExpired(.gemini) }
                        retried = true
                        current = try await token(true)
                        continue
                    }
                    guard (200..<300).contains(code) else {
                        throw await AssistantHTTP.httpError(status: code, body: bytes)
                    }
                    try await AssistantHTTP.readEvents(bytes) { event in
                        if let text = try Self.parse(event) { continuation.yield(text) }
                        return true
                    }
                    break
                }
                span.end(status.map { ["http.status_code": .int($0)] } ?? [:])
            } catch {
                span.end(status.map { ["http.status_code": .int($0)] } ?? [:], error: AssistantHTTP.spanError(error))
                throw error
            }
        }
    }

    // MARK: Request

    struct Part: Codable, Equatable { var text: String }
    struct Content: Codable, Equatable {
        var role: String?
        var parts: [Part]
    }
    struct RequestBody: Codable, Equatable {
        var contents: [Content]
        var systemInstruction: Content?
    }

    static func endpoint(model: String) -> URL {
        // Model ids are plain ([a-z0-9.-]); encode anyway so a stray setting can't change the path.
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        let safe = model.addingPercentEncoding(withAllowedCharacters: allowed) ?? model
        return URL(string: baseURL.absoluteString + safe + ":streamGenerateContent?alt=sse")!
    }

    static func makeRequest(model: String, body: Data, accessToken: String, quotaProject: String?) -> URLRequest {
        var request = URLRequest(url: endpoint(model: model))
        request.httpMethod = "POST"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        if let quotaProject { request.setValue(quotaProject, forHTTPHeaderField: "x-goog-user-project") }
        request.httpBody = body
        return request
    }

    static func requestBody(_ messages: [ChatMessage], system: String?) throws -> Data {
        let body = RequestBody(
            contents: messages.map { Content(role: $0.role == .user ? "user" : "model", parts: [Part(text: $0.text)]) },
            systemInstruction: system.flatMap { $0.isEmpty ? nil : Content(role: nil, parts: [Part(text: $0)]) }
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(body)
    }

    // MARK: Response

    /// Finish reasons that mean the model stopped because the content was withheld.
    static let refusalFinishReasons: Set<String> = [
        "SAFETY", "RECITATION", "BLOCKLIST", "PROHIBITED_CONTENT", "SPII", "IMAGE_SAFETY",
    ]

    /// The text in one `GenerateContentResponse` event, nil if it carries none. Throws
    /// `.refused` for a blocked prompt or a safety stop, and for an error object sent
    /// inside the stream.
    static func parse(_ event: SSEEvent) throws -> String? {
        let obj = try AssistantHTTP.json(event)

        if let err = obj["error"] as? [String: Any] {
            let status = (err["code"] as? Int) ?? 500
            throw AssistantError.http(status: status, message: err["message"] as? String)
        }
        if let feedback = obj["promptFeedback"] as? [String: Any],
           let reason = feedback["blockReason"] as? String, !reason.isEmpty {
            throw AssistantError.refused(reason: describe(reason))
        }
        guard let candidate = (obj["candidates"] as? [[String: Any]])?.first else { return nil }

        var text = ""
        if let parts = (candidate["content"] as? [String: Any])?["parts"] as? [[String: Any]] {
            for part in parts where (part["thought"] as? Bool) != true {
                if let t = part["text"] as? String { text += t }
            }
        }
        if let reason = candidate["finishReason"] as? String, refusalFinishReasons.contains(reason) {
            throw AssistantError.refused(reason: describe(reason))
        }
        return text.isEmpty ? nil : text
    }

    /// A readable reason for a block code.
    static func describe(_ code: String) -> String {
        switch code {
        case "SAFETY", "IMAGE_SAFETY": return "safety filter"
        case "RECITATION": return "recitation filter"
        case "BLOCKLIST": return "blocked term"
        case "PROHIBITED_CONTENT": return "prohibited content"
        case "SPII": return "sensitive personal information"
        default: return code.lowercased().replacingOccurrences(of: "_", with: " ")
        }
    }
}
