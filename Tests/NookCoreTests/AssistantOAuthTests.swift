import Foundation
import Testing
@testable import NookCore

@Suite struct AssistantOAuthTests {
    // MARK: PKCE

    @Test func challengeMatchesRFC7636AppendixB() {
        #expect(GoogleOAuth.codeChallenge(for: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
                == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    @Test func verifierIsUnreservedAndInRange() {
        let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        for length in [0, 43, 64, 128, 500] {
            let v = GoogleOAuth.makeCodeVerifier(length: length)
            #expect((43...128).contains(v.count))
            #expect(v.allSatisfy(allowed.contains))
        }
        let first = GoogleOAuth.makeCodeVerifier()
        let second = GoogleOAuth.makeCodeVerifier()
        #expect(first != second)
    }

    @Test func stateIsBase64URLWithoutPadding() {
        let s = GoogleOAuth.makeState()
        #expect(s.count >= 32)
        #expect(!s.contains("=") && !s.contains("+") && !s.contains("/"))
    }

    // MARK: Authorization URL

    @Test func authorizationURLHasEveryRequiredParameter() throws {
        let url = GoogleOAuth.authorizationURL(clientID: "123-abc.apps.googleusercontent.com",
                                               redirectURI: GoogleOAuth.redirectURI(port: 53682),
                                               codeChallenge: "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM",
                                               state: "st+ate/=")
        let c = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(c.scheme == "https" && c.host == "accounts.google.com" && c.path == "/o/oauth2/v2/auth")
        var q: [String: String] = [:]
        for item in c.queryItems ?? [] { q[item.name] = item.value }
        #expect(q["client_id"] == "123-abc.apps.googleusercontent.com")
        #expect(q["redirect_uri"] == "http://127.0.0.1:53682")
        #expect(q["response_type"] == "code")
        #expect(q["code_challenge"] == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
        #expect(q["code_challenge_method"] == "S256")
        #expect(q["state"] == "st+ate/=") // round-trips, '+' not turned into a space
        #expect(q["access_type"] == "offline")
        #expect(q["prompt"] == "consent")
        let scopes = Set((q["scope"] ?? "").split(separator: " ").map(String.init))
        #expect(scopes == Set(GoogleOAuth.scopes))
        #expect(scopes.contains("https://www.googleapis.com/auth/generative-language.retriever"))
        #expect(scopes.contains("openid") && scopes.contains("email"))
    }

    // MARK: Callback

    @Test func callbackWithMatchingStateGivesTheCode() {
        let line = "GET /?state=s1&code=4%2F0AbCd&scope=email%20openid HTTP/1.1"
        #expect(GoogleOAuth.parseCallback(requestLine: line, expectedState: "s1") == .code("4/0AbCd"))
    }

    @Test func callbackWithWrongOrMissingStateIsRefused() {
        #expect(GoogleOAuth.parseCallback(requestLine: "GET /?state=evil&code=c HTTP/1.1", expectedState: "s1") == .stateMismatch)
        #expect(GoogleOAuth.parseCallback(requestLine: "GET /?code=c HTTP/1.1", expectedState: "s1") == .stateMismatch)
        #expect(GoogleOAuth.parseCallback(requestLine: "GET /?state=s1x&code=c HTTP/1.1", expectedState: "s1") == .stateMismatch)
        // An error with a forged state is still refused, not reported.
        #expect(GoogleOAuth.parseCallback(requestLine: "GET /?error=access_denied&state=x HTTP/1.1", expectedState: "s1") == .stateMismatch)
    }

    @Test func callbackErrorIsReported() {
        #expect(GoogleOAuth.parseCallback(requestLine: "GET /?error=access_denied&state=s1 HTTP/1.1", expectedState: "s1")
                == .error("access_denied"))
    }

    @Test func otherRequestsAreNotTheCallback() {
        for line in ["GET /favicon.ico HTTP/1.1", "GET / HTTP/1.1", "POST /?code=c&state=s1 HTTP/1.1",
                     "GET /other?code=c&state=s1 HTTP/1.1", "garbage", ""] {
            #expect(GoogleOAuth.parseCallback(requestLine: line, expectedState: "s1") == .notCallback, "\(line)")
        }
    }

    // MARK: Tokens

    @Test func tokenResponseDecodes() throws {
        let json = #"{"access_token":"ya29.a0","expires_in":3599,"refresh_token":"1//0g","scope":"openid email","token_type":"Bearer","id_token":"x.y.z"}"#
        let t = try GoogleOAuth.decodeTokenResponse(Data(json.utf8))
        #expect(t.accessToken == "ya29.a0" && t.expiresIn == 3599 && t.refreshToken == "1//0g" && t.idToken == "x.y.z")

        let refreshOnly = try GoogleOAuth.decodeTokenResponse(Data(#"{"access_token":"a","expires_in":10,"token_type":"Bearer"}"#.utf8))
        #expect(refreshOnly.refreshToken == nil && refreshOnly.idToken == nil)

        #expect(throws: AssistantError.badResponse("token response")) {
            try GoogleOAuth.decodeTokenResponse(Data(#"{"expires_in":10}"#.utf8))
        }
    }

    @Test func needsRefresh() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        #expect(GoogleOAuth.needsRefresh(expiresAt: nil, now: now))
        #expect(GoogleOAuth.needsRefresh(expiresAt: now.addingTimeInterval(-1), now: now))
        #expect(GoogleOAuth.needsRefresh(expiresAt: now.addingTimeInterval(30), now: now, skew: 60))
        #expect(GoogleOAuth.needsRefresh(expiresAt: now.addingTimeInterval(60), now: now, skew: 60))
        #expect(!GoogleOAuth.needsRefresh(expiresAt: now.addingTimeInterval(61), now: now, skew: 60))
        #expect(!GoogleOAuth.needsRefresh(expiresAt: now.addingTimeInterval(3600), now: now))
    }

    static func jwt(_ payload: String) -> String {
        "eyJhbGciOiJSUzI1NiJ9." + GoogleOAuth.base64URL(Data(payload.utf8)) + ".c2ln"
    }

    @Test func emailFromIDToken() {
        // Payload length chosen so the base64url form needs padding restored.
        #expect(GoogleOAuth.email(fromIDToken: Self.jwt(#"{"iss":"https://accounts.google.com","email":"a.b@example.com","email_verified":true}"#))
                == "a.b@example.com")
        #expect(GoogleOAuth.email(fromIDToken: Self.jwt(#"{"sub":"1"}"#)) == nil)
        #expect(GoogleOAuth.email(fromIDToken: "not-a-jwt") == nil)
        #expect(GoogleOAuth.email(fromIDToken: "a.!!!.c") == nil)
    }

    // MARK: Config

    @Test func configFromInfoPlist() {
        let full = GoogleOAuthConfig(infoDictionary: [
            "NookGoogleClientID": " 123.apps.googleusercontent.com ",
            "NookGoogleClientSecret": "GOCSPX-x",
            "NookGoogleQuotaProject": "my-project",
        ])
        #expect(full.isConfigured && full.clientID == "123.apps.googleusercontent.com")
        #expect(full.clientSecret == "GOCSPX-x" && full.quotaProject == "my-project")

        #expect(!GoogleOAuthConfig(infoDictionary: nil).isConfigured)
        #expect(!GoogleOAuthConfig(infoDictionary: ["NookGoogleClientID": ""]).isConfigured)
        let unexpanded = GoogleOAuthConfig(infoDictionary: ["NookGoogleClientID": "$(NOOK_GOOGLE_CLIENT_ID)",
                                                            "NookGoogleQuotaProject": ""])
        #expect(!unexpanded.isConfigured && unexpanded.quotaProject == nil)
    }

    // MARK: Secret store

    @Test func inMemoryStoreAddsUpdatesDeletes() throws {
        let s = InMemorySecretStore()
        #expect(try s.get("k") == nil)
        try s.set("a", for: "k")
        try s.set("b", for: "k")
        #expect(try s.get("k") == "b")
        try s.delete("k")
        try s.delete("k")
        #expect(try s.get("k") == nil)
    }
}

@Suite struct AssistantSessionTests {
    @Test func submitEmptyGoesIdle() {
        var s = AssistantSession()
        s.startListening()
        #expect(s.submit("   \n") == nil)
        #expect(s.phase == .idle)
        #expect(s.history.isEmpty)
    }

    @Test func fragmentsAnswerAndFinishAppendsHistory() {
        var s = AssistantSession()
        s.startListening()
        s.heard("what's the")
        #expect(s.phase == .listening(partial: "what's the"))
        let sent = s.submit(" what's the time ")
        #expect(sent == [ChatMessage(role: .user, text: "what's the time")])
        #expect(s.phase == .thinking)
        s.received("It's ")
        #expect(s.phase == .answering)
        s.received("noon.")
        #expect(s.draft == "It's noon.")
        s.finish()
        #expect(s.phase == .idle)
        #expect(s.history == [ChatMessage(role: .user, text: "what's the time"),
                              ChatMessage(role: .assistant, text: "It's noon.")])
    }

    @Test func failureDropsTheDanglingQuestion() {
        var s = AssistantSession()
        _ = s.submit("one")
        s.received("1")
        s.finish()
        _ = s.submit("two")
        s.fail(.http(status: 500, message: nil))
        #expect(s.phase == .failed(.http(status: 500, message: nil)))
        #expect(s.history.map(\.text) == ["one", "1"])
        #expect(!s.isBusy)
    }

    @Test func finishWithNoTextDropsTheQuestion() {
        var s = AssistantSession()
        _ = s.submit("hello")
        s.finish()
        #expect(s.history.isEmpty)
        #expect(s.phase == .idle)
    }

    @Test func cancelledGoesIdle() {
        var s = AssistantSession()
        _ = s.submit("q")
        s.received("partial")
        s.fail(.cancelled)
        #expect(s.phase == .idle)
        #expect(s.history.isEmpty)
        #expect(s.draft.isEmpty)
    }

    @Test func fragmentsOutsideAnAnswerAreIgnored() {
        var s = AssistantSession()
        s.received("stray")
        #expect(s.phase == .idle && s.draft.isEmpty)
    }

    @Test func historyTrimNeverStartsWithAssistant() {
        var s = AssistantSession(maxHistory: 3)
        for i in 0..<5 {
            let sent = s.submit("q\(i)")
            #expect(sent?.first?.role == .user)
            s.received("a\(i)")
            s.finish()
            #expect(s.history.count <= 3)
            #expect(s.history.first?.role == .user)
        }
        #expect(s.history.last == ChatMessage(role: .assistant, text: "a4"))
    }
}
