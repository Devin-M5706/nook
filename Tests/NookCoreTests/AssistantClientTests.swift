import Foundation
import Testing
@testable import NookCore

/// Everything that goes through `StubURLProtocol` (one global handler), so serialized.
@Suite(.serialized) struct AssistantNetworkTests {
    let conversation = [
        ChatMessage(role: .user, text: "Capital of France?"),
        ChatMessage(role: .assistant, text: "Paris."),
        ChatMessage(role: .user, text: "Say it again."),
    ]

    // MARK: Grok

    @Test func grokMissingKeyMakesNoRequest() async {
        StubURLProtocol.install { _ in .body(200, Data()) }
        for key in [nil, "", "   "] as [String?] {
            let client = GrokClient(apiKey: { key }, session: StubURLProtocol.session())
            let r = await collect(client.stream(conversation, system: "sys"))
            #expect(r.error == .notConnected(.grok))
            #expect(r.text.isEmpty)
        }
        #expect(StubURLProtocol.requests.isEmpty)
    }

    @Test func grokRequestShape() async throws {
        StubURLProtocol.install { _ in .body(200, (try? fixture("grok-stream", "txt")) ?? Data()) }
        let client = GrokClient(model: "  ", apiKey: { "xai-test" }, session: StubURLProtocol.session())
        #expect(client.model == GrokClient.defaultModel)
        _ = await collect(client.stream(conversation, system: AssistantPrompt.system))

        let seen = try #require(StubURLProtocol.requests.first)
        #expect(StubURLProtocol.requests.count == 1)
        #expect(seen.request.url?.absoluteString == "https://api.x.ai/v1/responses")
        #expect(seen.request.httpMethod == "POST")
        #expect(seen.request.value(forHTTPHeaderField: "Authorization") == "Bearer xai-test")
        let json = try #require(seen.json)
        #expect(json["model"] as? String == GrokClient.defaultModel)
        #expect(json["stream"] as? Bool == true)
        #expect(json["store"] as? Bool == false)
        #expect(json["instructions"] as? String == AssistantPrompt.system)
        let input = try #require(json["input"] as? [[String: String]])
        #expect(input == [["role": "user", "content": "Capital of France?"],
                          ["role": "assistant", "content": "Paris."],
                          ["role": "user", "content": "Say it again."]])
    }

    @Test func grokStreamsDeltasFromChunkedCapture() async throws {
        let body = try fixture("grok-stream", "txt")
        StubURLProtocol.install { _ in .body(200, body, chunkSize: 37) }
        let client = GrokClient(model: "grok-4.3", apiKey: { "k" }, session: StubURLProtocol.session())
        let r = await collect(client.stream(conversation, system: nil))
        #expect(r.error == nil)
        #expect(r.fragments == ["The capital", " of France", " is Paris — café."])
        let json = try #require(StubURLProtocol.requests.first?.json)
        #expect(json["model"] as? String == "grok-4.3")
        #expect(json["instructions"] == nil)
    }

    @Test func grokHTTPErrorCarriesProviderMessage() async throws {
        let body = try fixture("grok-error", "json")
        StubURLProtocol.install { _ in .body(400, body, contentType: "application/json") }
        let client = GrokClient(apiKey: { "bad" }, session: StubURLProtocol.session())
        let r = await collect(client.stream(conversation, system: nil))
        #expect(r.error == .http(status: 400, message: "Incorrect API key provided: xa***ey. You can obtain an API key from https://console.x.ai."))
    }

    @Test func nonJSONErrorBodyHasNoMessage() async {
        StubURLProtocol.install { _ in .body(502, Data("<html>Bad gateway</html>".utf8), contentType: "text/html") }
        let client = GrokClient(apiKey: { "k" }, session: StubURLProtocol.session())
        let r = await collect(client.stream(conversation, system: nil))
        #expect(r.error == .http(status: 502, message: nil))
    }

    @Test func grokLegacyChatCompletionsStreamAlsoParses() async {
        let body = """
        data: {"id":"c1","object":"chat.completion.chunk","choices":[{"index":0,"delta":{"role":"assistant","content":"Hi"}}]}

        data: {"id":"c1","object":"chat.completion.chunk","choices":[{"index":0,"delta":{"content":" there"},"finish_reason":"stop"}]}

        data: [DONE]


        """
        StubURLProtocol.install { _ in .body(200, Data(body.utf8), chunkSize: 5) }
        let client = GrokClient(apiKey: { "k" }, session: StubURLProtocol.session())
        let r = await collect(client.stream(conversation, system: nil))
        #expect(r.error == nil)
        #expect(r.text == "Hi there")
    }

    // MARK: Gemini

    private func gemini(_ tokens: TokenSource, project: String? = nil, model: String = GeminiClient.defaultModel) -> GeminiClient {
        GeminiClient(model: model, quotaProject: project, session: StubURLProtocol.session()) { force in
            try tokens.next(force)
        }
    }

    @Test func geminiRequestShape() async throws {
        StubURLProtocol.install { _ in .body(200, (try? fixture("gemini-stream", "txt")) ?? Data()) }
        _ = await collect(gemini(TokenSource(["ya29.tok"]), project: "my-proj").stream(conversation, system: "Be brief."))

        let seen = try #require(StubURLProtocol.requests.first)
        #expect(seen.request.url?.absoluteString ==
                "https://generativelanguage.googleapis.com/v1beta/models/\(GeminiClient.defaultModel):streamGenerateContent?alt=sse")
        #expect(seen.request.value(forHTTPHeaderField: "Authorization") == "Bearer ya29.tok")
        #expect(seen.request.value(forHTTPHeaderField: "x-goog-user-project") == "my-proj")
        let json = try #require(seen.json)
        let contents = try #require(json["contents"] as? [[String: Any]])
        #expect(contents.map { $0["role"] as? String } == ["user", "model", "user"])
        #expect(contents.map { (($0["parts"] as? [[String: String]])?.first?["text"]) } ==
                ["Capital of France?", "Paris.", "Say it again."])
        let system = try #require(json["systemInstruction"] as? [String: Any])
        #expect((system["parts"] as? [[String: String]]) == [["text": "Be brief."]])
        #expect(system["role"] == nil)
    }

    @Test func geminiOmitsQuotaHeaderAndSystemWhenAbsent() async throws {
        StubURLProtocol.install { _ in .body(200, (try? fixture("gemini-stream", "txt")) ?? Data()) }
        _ = await collect(gemini(TokenSource(["t"]), project: "  ", model: "gemini-3.6-flash").stream(conversation, system: nil))
        let seen = try #require(StubURLProtocol.requests.first)
        #expect(seen.request.value(forHTTPHeaderField: "x-goog-user-project") == nil)
        #expect(seen.request.url?.path.hasSuffix("/models/gemini-3.6-flash:streamGenerateContent") == true)
        #expect(seen.json?["systemInstruction"] == nil)
    }

    @Test func geminiStreamsText() async throws {
        let body = try fixture("gemini-stream", "txt")
        StubURLProtocol.install { _ in .body(200, body, chunkSize: 23) }
        let r = await collect(gemini(TokenSource(["t"])).stream(conversation, system: nil))
        #expect(r.error == nil)
        #expect(r.fragments == ["The capital", " of France is Paris — café."])
    }

    @Test func geminiSafetyStopIsRefused() async throws {
        let body = try fixture("gemini-safety", "txt")
        StubURLProtocol.install { _ in .body(200, body) }
        let r = await collect(gemini(TokenSource(["t"])).stream(conversation, system: nil))
        #expect(r.text == "Well, ")
        #expect(r.error == .refused(reason: "safety filter"))
    }

    @Test func geminiBlockedPromptIsRefused() async throws {
        let body = try fixture("gemini-blocked", "txt")
        StubURLProtocol.install { _ in .body(200, body) }
        let r = await collect(gemini(TokenSource(["t"])).stream(conversation, system: nil))
        #expect(r.text.isEmpty)
        #expect(r.error == .refused(reason: "prohibited content"))
    }

    @Test func geminiHTTPErrorCarriesGoogleMessage() async throws {
        let body = try fixture("gemini-error", "json")
        StubURLProtocol.install { _ in .body(403, body, contentType: "application/json") }
        let r = await collect(gemini(TokenSource(["t"])).stream(conversation, system: nil))
        #expect(r.error == .http(status: 403, message: "Request had insufficient authentication scopes."))
    }

    @Test func geminiNotSignedInMakesNoRequest() async {
        StubURLProtocol.install { _ in .body(200, Data()) }
        let r = await collect(gemini(TokenSource([], error: .notConnected(.gemini))).stream(conversation, system: nil))
        #expect(r.error == .notConnected(.gemini))
        let blank = await collect(gemini(TokenSource([""])).stream(conversation, system: nil))
        #expect(blank.error == .notConnected(.gemini))
        #expect(StubURLProtocol.requests.isEmpty)
    }

    @Test func gemini401RefreshesOnceAndRetries() async throws {
        let body = try fixture("gemini-stream", "txt")
        StubURLProtocol.install { req in
            req.value(forHTTPHeaderField: "Authorization") == "Bearer fresh"
                ? .body(200, body)
                : .body(401, Data(#"{"error":{"code":401,"message":"expired","status":"UNAUTHENTICATED"}}"#.utf8))
        }
        let tokens = TokenSource(["stale", "fresh"])
        let r = await collect(gemini(tokens).stream(conversation, system: nil))
        #expect(r.error == nil)
        #expect(r.text == "The capital of France is Paris — café.")
        #expect(tokens.forced == [false, true])
        #expect(StubURLProtocol.requests.count == 2)
    }

    @Test func gemini401TwiceIsSignInExpired() async {
        StubURLProtocol.install { _ in .body(401, Data()) }
        let tokens = TokenSource(["a", "b"])
        let r = await collect(gemini(tokens).stream(conversation, system: nil))
        #expect(r.error == .signInExpired(.gemini))
        #expect(tokens.forced == [false, true])
        #expect(StubURLProtocol.requests.count == 2)
    }

    // MARK: Google sign-in

    private func signIn(_ store: SecretStore, secret: String? = "GOCSPX-test") -> GoogleSignIn {
        GoogleSignIn(config: GoogleOAuthConfig(clientID: "cid.apps.googleusercontent.com", clientSecret: secret),
                     store: store, session: StubURLProtocol.session())
    }

    @Test func accessTokenNeedsConfigAndSignIn() async {
        StubURLProtocol.install { _ in .body(200, Data()) }
        let unconfigured = GoogleSignIn(config: GoogleOAuthConfig(clientID: ""), store: InMemorySecretStore(),
                                        session: StubURLProtocol.session())
        await #expect(throws: AssistantError.signInNotConfigured) { try await unconfigured.accessToken() }
        await #expect(throws: AssistantError.signInNotConfigured) { try await unconfigured.signIn(open: { _ in /* never reached: no client ID */ }) }
        await #expect(throws: AssistantError.notConnected(.gemini)) { try await signIn(InMemorySecretStore()).accessToken() }
        #expect(StubURLProtocol.requests.isEmpty)
    }

    @Test func accessTokenRefreshesThenCaches() async throws {
        StubURLProtocol.install { _ in
            .body(200, Data(#"{"access_token":"ya29.new","expires_in":3599,"token_type":"Bearer"}"#.utf8), contentType: "application/json")
        }
        let store = InMemorySecretStore([SecretAccount.googleRefreshToken: "1//refresh"])
        let auth = signIn(store)
        #expect(await auth.isSignedIn)
        #expect(try await auth.accessToken() == "ya29.new")
        #expect(try await auth.accessToken() == "ya29.new")
        #expect(StubURLProtocol.requests.count == 1)
        let form = try #require(StubURLProtocol.requests.first?.form)
        #expect(form == ["client_id": "cid.apps.googleusercontent.com", "client_secret": "GOCSPX-test",
                         "refresh_token": "1//refresh", "grant_type": "refresh_token"])
        #expect(StubURLProtocol.requests.first?.request.url == GoogleOAuth.tokenEndpoint)

        _ = try await auth.accessToken(forceRefresh: true)
        #expect(StubURLProtocol.requests.count == 2)
    }

    @Test func rejectedRefreshTokenIsForgottenAndExpired() async throws {
        StubURLProtocol.install { _ in
            .body(400, Data(#"{"error":"invalid_grant","error_description":"Token has been expired or revoked."}"#.utf8),
                  contentType: "application/json")
        }
        let store = InMemorySecretStore([SecretAccount.googleRefreshToken: "1//dead"])
        let auth = signIn(store, secret: nil)
        await #expect(throws: AssistantError.signInExpired(.gemini)) { try await auth.accessToken() }
        #expect(try store.get(SecretAccount.googleRefreshToken) == nil)
        #expect(StubURLProtocol.requests.first?.form["client_secret"] == nil)
        await #expect(throws: AssistantError.notConnected(.gemini)) { try await auth.accessToken() }
    }

    @Test func signOutForgetsAndRevokes() async throws {
        StubURLProtocol.install { _ in .body(200, Data()) }
        let store = InMemorySecretStore([SecretAccount.googleRefreshToken: "1//r", SecretAccount.googleEmail: "a@b.c"])
        let auth = signIn(store)
        #expect(await auth.email == "a@b.c")
        await auth.signOut()
        #expect(await !auth.isSignedIn)
        #expect(await auth.email == nil)
        #expect(StubURLProtocol.requests.first?.request.url == GoogleOAuth.revokeEndpoint)
        #expect(StubURLProtocol.requests.first?.form["token"] == "1//r")
    }

    /// The whole loopback flow against a real listener on 127.0.0.1: a forged redirect is
    /// refused, the real one is accepted, and the code is exchanged with the PKCE verifier.
    @Test func loopbackSignInEndToEnd() async throws {
        let idToken = AssistantOAuthTests.jwt(#"{"email":"me@example.com"}"#)
        StubURLProtocol.install { _ in
            .body(200, Data(#"{"access_token":"ya29.first","expires_in":3599,"refresh_token":"1//new","id_token":"\#(idToken)","token_type":"Bearer"}"#.utf8),
                  contentType: "application/json")
        }
        let store = InMemorySecretStore()
        let auth = signIn(store)
        let browser = URLSession(configuration: .ephemeral)
        let statuses = StatusLog()

        let email = try await auth.signIn(open: { url in
            Task {
                let c = URLComponents(url: url, resolvingAgainstBaseURL: false)!
                let q = Dictionary(uniqueKeysWithValues: (c.queryItems ?? []).map { ($0.name, $0.value ?? "") })
                let redirect = q["redirect_uri"]!
                for target in ["/favicon.ico", "/?code=forged&state=wrong", "/?code=4%2Freal&state=\(q["state"]!)&scope=email"] {
                    let (_, response) = try await browser.data(from: URL(string: redirect + target)!)
                    statuses.append((response as! HTTPURLResponse).statusCode)
                }
            }
        }, timeout: 10)

        #expect(email == "me@example.com")
        #expect(try store.get(SecretAccount.googleRefreshToken) == "1//new")
        #expect(try store.get(SecretAccount.googleEmail) == "me@example.com")
        let form = try #require(StubURLProtocol.requests.first?.form)
        #expect(form["code"] == "4/real")
        #expect(form["grant_type"] == "authorization_code")
        #expect(form["redirect_uri"]?.hasPrefix("http://127.0.0.1:") == true)
        #expect((43...128).contains(form["code_verifier"]?.count ?? 0))
        #expect(try await auth.accessToken() == "ya29.first") // cached from the exchange
        #expect(StubURLProtocol.requests.count == 1)

        // The browser saw 404 for the favicon and 400 for the forged redirect.
        for _ in 0..<50 where statuses.values.count < 3 { try await Task.sleep(nanoseconds: 20_000_000) }
        #expect(statuses.values == [404, 400, 200])
    }

    @Test func loopbackSignInTimesOut() async {
        StubURLProtocol.install { _ in .body(200, Data()) }
        let auth = signIn(InMemorySecretStore())
        await #expect(throws: AssistantError.network("Sign-in timed out")) {
            try await auth.signIn(open: { _ in /* no browser: let it time out */ }, timeout: 0.2)
        }
        #expect(StubURLProtocol.requests.isEmpty)
    }

    @Test func loopbackSignInDeniedIsCancelled() async {
        StubURLProtocol.install { _ in .body(200, Data()) }
        let auth = signIn(InMemorySecretStore())
        await #expect(throws: AssistantError.cancelled) {
            try await auth.signIn(open: { url in
                Task {
                    let c = URLComponents(url: url, resolvingAgainstBaseURL: false)!
                    let q = Dictionary(uniqueKeysWithValues: (c.queryItems ?? []).map { ($0.name, $0.value ?? "") })
                    _ = try await URLSession(configuration: .ephemeral)
                        .data(from: URL(string: q["redirect_uri"]! + "/?error=access_denied&state=\(q["state"]!)")!)
                }
            }, timeout: 10)
        }
        #expect(StubURLProtocol.requests.isEmpty)
    }
}

final class StatusLog: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [Int] = []
    func append(_ v: Int) { lock.withLock { items.append(v) } }
    var values: [Int] { lock.withLock { items } }
}

@Suite struct AssistantParsingTests {
    @Test func grokEventKinds() throws {
        func ev(_ json: String) -> SSEEvent { SSEEvent(data: json) }
        #expect(try GrokClient.parse(ev(#"{"type":"response.output_text.delta","delta":"x"}"#)) == .text("x"))
        #expect(try GrokClient.parse(ev(#"{"type":"response.created"}"#)) == .ignore)
        #expect(try GrokClient.parse(ev(#"{"type":"response.completed"}"#)) == .done)
        #expect(try GrokClient.parse(ev(#"{"type":"response.incomplete","response":{"incomplete_details":{"reason":"max_output_tokens"}}}"#)) == .done)
        #expect(throws: AssistantError.refused(reason: nil)) {
            try GrokClient.parse(ev(#"{"type":"response.incomplete","response":{"incomplete_details":{"reason":"content_filter"}}}"#))
        }
        #expect(throws: AssistantError.refused(reason: "I can't help with that.")) {
            try GrokClient.parse(ev(#"{"type":"response.refusal.done","refusal":"I can't help with that."}"#))
        }
        #expect(throws: AssistantError.badResponse("overloaded")) {
            try GrokClient.parse(ev(#"{"type":"response.failed","response":{"error":{"code":"server_error","message":"overloaded"}}}"#))
        }
        #expect(throws: AssistantError.badResponse("unreadable stream event")) {
            try GrokClient.parse(ev("not json"))
        }
    }

    @Test func geminiSkipsThoughtParts() throws {
        let e = SSEEvent(data: #"{"candidates":[{"content":{"parts":[{"text":"hmm","thought":true},{"text":"Answer"}],"role":"model"}}]}"#)
        #expect(try GeminiClient.parse(e) == "Answer")
        #expect(try GeminiClient.parse(SSEEvent(data: #"{"usageMetadata":{}}"#)) == nil)
    }

    @Test func errorMessageExtraction() {
        #expect(AssistantHTTP.errorMessage(from: Data(#"{"error":{"message":"m1"}}"#.utf8)) == "m1")
        #expect(AssistantHTTP.errorMessage(from: Data(#"[{"error":{"code":400,"message":"m2"}}]"#.utf8)) == "m2")
        #expect(AssistantHTTP.errorMessage(from: Data(#"{"code":"x","error":"m3"}"#.utf8)) == "m3")
        #expect(AssistantHTTP.errorMessage(from: Data(#"{"message":"m4"}"#.utf8)) == "m4")
        #expect(AssistantHTTP.errorMessage(from: Data(#"{"error":{"message":"  "}}"#.utf8)) == nil)
        #expect(AssistantHTTP.errorMessage(from: Data()) == nil)
    }
}
