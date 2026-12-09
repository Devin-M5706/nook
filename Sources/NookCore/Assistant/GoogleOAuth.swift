import CryptoKit
import Foundation
import Network
import Security

/// The OAuth client baked into this copy of Nook, read from the app's Info.plist.
///
/// Create it in Google Cloud Console as an OAuth client of type "Desktop app" (as the
/// Gemini OAuth guide says). Desktop clients are public clients: Google issues a
/// `client_secret` for them, but it ships inside the app and is not a secret, so it is
/// optional here and sent only when present (Google's token endpoint currently expects it
/// for Desktop clients). PKCE is what protects the code exchange.
public struct GoogleOAuthConfig: Equatable, Sendable {
    public static let clientIDKey = "NookGoogleClientID"
    public static let clientSecretKey = "NookGoogleClientSecret"
    public static let quotaProjectKey = "NookGoogleQuotaProject"

    public var clientID: String
    public var clientSecret: String?
    /// Sent as `x-goog-user-project` so Gemini bills/quotas the right Cloud project.
    public var quotaProject: String?

    public init(clientID: String, clientSecret: String? = nil, quotaProject: String? = nil) {
        func clean(_ s: String?) -> String? {
            let t = s?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            // An unexpanded build setting like "$(GOOGLE_CLIENT_ID)" counts as missing.
            return t.isEmpty || t.hasPrefix("$(") ? nil : t
        }
        self.clientID = clean(clientID) ?? ""
        self.clientSecret = clean(clientSecret)
        self.quotaProject = clean(quotaProject)
    }

    public init(infoDictionary: [String: Any]?) {
        self.init(clientID: infoDictionary?[Self.clientIDKey] as? String ?? "",
                  clientSecret: infoDictionary?[Self.clientSecretKey] as? String,
                  quotaProject: infoDictionary?[Self.quotaProjectKey] as? String)
    }

    public static func fromBundle(_ bundle: Bundle = .main) -> GoogleOAuthConfig {
        GoogleOAuthConfig(infoDictionary: bundle.infoDictionary)
    }

    public var isConfigured: Bool { !clientID.isEmpty }
}

/// The pure parts of Google's installed-app OAuth flow (loopback redirect + PKCE).
/// https://developers.google.com/identity/protocols/oauth2/native-app
public enum GoogleOAuth {
    public static let authorizationEndpoint = URL(string: "https://accounts.google.com/o/oauth2/v2/auth")!
    public static let tokenEndpoint = URL(string: "https://oauth2.googleapis.com/token")!
    public static let revokeEndpoint = URL(string: "https://oauth2.googleapis.com/revoke")!

    /// Scopes requested at sign-in.
    ///
    /// From https://ai.google.dev/gemini-api/docs/oauth (aistudio.google.com/docs/oauth),
    /// checked 2026-12-09: the guide's gcloud setup requests both `cloud-platform` and
    /// `generative-language.retriever`, and its REST example calls the API with that token.
    /// (Its Python sample asks only for `generative-language.retriever` but only lists
    /// models, so whether that scope alone covers generateContent is unverified; both are
    /// requested.) `openid email` lets Settings show which account is signed in.
    public static let scopes = [
        "https://www.googleapis.com/auth/generative-language.retriever",
        "https://www.googleapis.com/auth/cloud-platform",
        "openid",
        "email",
    ]

    // MARK: PKCE (RFC 7636)

    static let unreserved = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    /// A random code verifier from the unreserved set. `length` is clamped to 43...128.
    public static func makeCodeVerifier(length: Int = 64) -> String {
        let n = min(128, max(43, length))
        var g = SystemRandomNumberGenerator()
        return String((0..<n).map { _ in unreserved[Int.random(in: 0..<unreserved.count, using: &g)] })
    }

    /// S256 challenge: base64url(SHA256(ASCII(verifier))), no padding.
    public static func codeChallenge(for verifier: String) -> String {
        base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    /// An unguessable `state` value.
    public static func makeState() -> String {
        var g = SystemRandomNumberGenerator()
        return base64URL(Data((0..<24).map { _ in UInt8.random(in: 0...255, using: &g) }))
    }

    public static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func base64URLDecode(_ s: String) -> Data? {
        var b = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b.count % 4 != 0 { b += "=" }
        return Data(base64Encoded: b)
    }

    // MARK: Authorization request

    public static func redirectURI(port: UInt16) -> String { "http://127.0.0.1:\(port)" }

    public static func authorizationURL(clientID: String, redirectURI: String, codeChallenge: String,
                                        state: String, scopes: [String] = GoogleOAuth.scopes) -> URL {
        var c = URLComponents(url: authorizationEndpoint, resolvingAgainstBaseURL: false)!
        let items: [(String, String)] = [
            ("client_id", clientID),
            ("redirect_uri", redirectURI),
            ("response_type", "code"),
            ("scope", scopes.joined(separator: " ")),
            ("code_challenge", codeChallenge),
            ("code_challenge_method", "S256"),
            ("state", state),
            ("access_type", "offline"),   // ask for a refresh token
            ("prompt", "consent"),        // ...every time, so re-sign-in always gets one
        ]
        c.percentEncodedQuery = items.map { "\($0.0)=\(formEncode($0.1))" }.joined(separator: "&")
        return c.url!
    }

    /// application/x-www-form-urlencoded value encoding (only unreserved characters left bare).
    static func formEncode(_ s: String) -> String {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    static func formBody(_ fields: [(String, String?)]) -> Data {
        Data(fields.compactMap { k, v in v.map { "\(k)=\(formEncode($0))" } }.joined(separator: "&").utf8)
    }

    // MARK: Loopback callback

    public enum Callback: Equatable, Sendable {
        /// Not the redirect (a favicon request, say): answer 404 and keep waiting.
        case notCallback
        case code(String)
        /// Google sent `error=` (e.g. `access_denied` when the user clicks Cancel).
        case error(String)
        /// `state` didn't match: possibly forged. Refused.
        case stateMismatch
    }

    /// Interpret the browser's redirect from its HTTP request line,
    /// e.g. `GET /?state=…&code=…&scope=… HTTP/1.1`.
    public static func parseCallback(requestLine: String, expectedState: String) -> Callback {
        let parts = requestLine.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ")
        guard parts.count >= 2, parts[0] == "GET",
              let c = URLComponents(string: String(parts[1])),
              c.path == "/" || c.path.isEmpty
        else { return .notCallback }
        let items = c.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        let code = value("code")
        let error = value("error")
        let state = value("state")
        guard code != nil || error != nil else { return .notCallback }
        guard let state, !expectedState.isEmpty, constantTimeEqual(state, expectedState) else { return .stateMismatch }
        if let error { return .error(error) }
        if let code, !code.isEmpty { return .code(code) }
        return .notCallback
    }

    static func constantTimeEqual(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8)
        let y = Array(b.utf8)
        guard x.count == y.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<x.count { diff |= x[i] ^ y[i] }
        return diff == 0
    }

    // MARK: Tokens

    public struct TokenResponse: Decodable, Equatable, Sendable {
        public var accessToken: String
        public var expiresIn: Int
        public var refreshToken: String?
        public var idToken: String?
        public var scope: String?

        enum CodingKeys: String, CodingKey {
            case accessToken = "access_token"
            case expiresIn = "expires_in"
            case refreshToken = "refresh_token"
            case idToken = "id_token"
            case scope
        }
    }

    struct TokenError: Decodable {
        var error: String
        var errorDescription: String?
        enum CodingKeys: String, CodingKey {
            case error
            case errorDescription = "error_description"
        }
    }

    public static func decodeTokenResponse(_ data: Data) throws -> TokenResponse {
        do {
            return try JSONDecoder().decode(TokenResponse.self, from: data)
        } catch {
            throw AssistantError.badResponse("token response")
        }
    }

    /// True when the token is expired or will be within `skew`.
    public static func needsRefresh(expiresAt: Date?, now: Date = Date(), skew: TimeInterval = 60) -> Bool {
        guard let expiresAt else { return true }
        return expiresAt.timeIntervalSince(now) <= skew
    }

    /// The `email` claim of an ID token, for display only. The signature is NOT verified:
    /// the token came straight from Google's token endpoint over TLS, and the address is
    /// only shown in Settings, never used to authorise anything.
    public static func email(fromIDToken jwt: String) -> String? {
        let segments = jwt.split(separator: ".", omittingEmptySubsequences: false)
        guard segments.count >= 2,
              let data = base64URLDecode(String(segments[1])),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let email = obj["email"] as? String, !email.isEmpty
        else { return nil }
        return email
    }
}

// MARK: - Runtime

/// Google sign-in for Gemini: loopback OAuth with PKCE, refresh token in the keychain,
/// access tokens refreshed on demand.
///
/// UI usage:
/// ```
/// let signIn = GoogleSignIn(config: .fromBundle(), store: KeychainStore())
/// let email = try await signIn.signIn(open: { NSWorkspace.shared.open($0) })
/// let gemini = GeminiClient(quotaProject: signIn.config.quotaProject) { force in
///     try await signIn.accessToken(forceRefresh: force)
/// }
/// ```
public actor GoogleSignIn {
    public nonisolated let config: GoogleOAuthConfig
    private let store: SecretStore
    private let session: URLSession
    private let now: @Sendable () -> Date

    private var cachedToken: String?
    private var cachedExpiry: Date?
    private var refreshing: Task<String, Error>?
    private var activeServer: LoopbackServer?

    public init(config: GoogleOAuthConfig, store: SecretStore, session: URLSession = .shared,
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.config = config
        self.store = store
        self.session = session
        self.now = now
    }

    /// Whether a refresh token is stored (i.e. the user signed in and hasn't signed out).
    public var isSignedIn: Bool {
        ((try? store.get(SecretAccount.googleRefreshToken)) ?? nil)?.isEmpty == false
    }

    /// The signed-in account's address, if Google sent one.
    public var email: String? {
        (try? store.get(SecretAccount.googleEmail)) ?? nil
    }

    /// Run the browser sign-in. Opens Google's consent page via `open` (the app passes
    /// `NSWorkspace.shared.open`), waits for the redirect to a one-shot listener on
    /// 127.0.0.1, exchanges the code and stores the refresh token. Returns the account's
    /// email when available.
    ///
    /// Throws `.signInNotConfigured` without a client ID, `.cancelled` if the user
    /// declines or the task is cancelled, `.network("Sign-in timed out")` after `timeout`.
    @discardableResult
    public func signIn(open: @escaping @Sendable (URL) -> Void,
                       timeout: TimeInterval = 180) async throws -> String? {
        guard config.isConfigured else { throw AssistantError.signInNotConfigured }
        activeServer?.stop()

        let verifier = GoogleOAuth.makeCodeVerifier()
        let state = GoogleOAuth.makeState()
        let server = LoopbackServer(expectedState: state)
        activeServer = server
        defer {
            server.stop()
            if activeServer === server { activeServer = nil }
        }

        let span = Trace.span("assistant.signin", attributes: ["provider": "gemini"])
        do {
            let port = try await server.start()
            let redirect = GoogleOAuth.redirectURI(port: port)
            let url = GoogleOAuth.authorizationURL(clientID: config.clientID, redirectURI: redirect,
                                                   codeChallenge: GoogleOAuth.codeChallenge(for: verifier),
                                                   state: state)
            open(url)
            let code = try await server.waitForCode(timeout: timeout)
            let tokens = try await exchange(code: code, verifier: verifier, redirectURI: redirect)
            guard let refresh = tokens.refreshToken, !refresh.isEmpty else {
                throw AssistantError.badResponse("Google sent no refresh token")
            }
            try store.set(refresh, for: SecretAccount.googleRefreshToken)
            let email = tokens.idToken.flatMap(GoogleOAuth.email(fromIDToken:))
            if let email { try store.set(email, for: SecretAccount.googleEmail) }
            else { try store.delete(SecretAccount.googleEmail) }
            remember(tokens)
            span.end()
            return email
        } catch {
            span.end(error: AssistantHTTP.spanError(error))
            throw AssistantHTTP.map(error)
        }
    }

    /// Abort an in-progress `signIn` (it throws `.cancelled`).
    public func cancelSignIn() {
        activeServer?.cancel()
    }

    /// A valid access token, refreshing it first if it's missing, near expiry, or
    /// `forceRefresh` (the API just rejected it). Throws `.notConnected(.gemini)` when
    /// not signed in, `.signInExpired(.gemini)` when Google rejects the refresh token
    /// (which is then forgotten).
    public func accessToken(forceRefresh: Bool = false) async throws -> String {
        guard config.isConfigured else { throw AssistantError.signInNotConfigured }
        if !forceRefresh, let cachedToken,
           !GoogleOAuth.needsRefresh(expiresAt: cachedExpiry, now: now()) {
            return cachedToken
        }
        if let refreshing { return try await refreshing.value }
        let task = Task { try await self.refresh() }
        refreshing = task
        defer { refreshing = nil }
        return try await task.value
    }

    /// Forget the stored tokens. With `revoke`, also tell Google to revoke the grant
    /// (best effort; failure doesn't stop the local sign-out).
    public func signOut(revoke: Bool = true) async {
        let refresh = (try? store.get(SecretAccount.googleRefreshToken)) ?? nil
        let access = cachedToken
        try? store.delete(SecretAccount.googleRefreshToken)
        try? store.delete(SecretAccount.googleEmail)
        cachedToken = nil
        cachedExpiry = nil
        guard revoke, let token = refresh ?? access, !token.isEmpty else { return }
        var request = URLRequest(url: GoogleOAuth.revokeEndpoint)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = GoogleOAuth.formBody([("token", token)])
        _ = try? await session.data(for: request)
    }

    // MARK: Token endpoint

    private func remember(_ tokens: GoogleOAuth.TokenResponse) {
        cachedToken = tokens.accessToken
        cachedExpiry = now().addingTimeInterval(TimeInterval(tokens.expiresIn))
    }

    private func refresh() async throws -> String {
        guard let refresh = try store.get(SecretAccount.googleRefreshToken), !refresh.isEmpty else {
            throw AssistantError.notConnected(.gemini)
        }
        let body = GoogleOAuth.formBody([
            ("client_id", config.clientID),
            ("client_secret", config.clientSecret),
            ("refresh_token", refresh),
            ("grant_type", "refresh_token"),
        ])
        do {
            let tokens = try await postToken(body)
            // Google may rotate the refresh token; keep the newest.
            if let rotated = tokens.refreshToken, !rotated.isEmpty, rotated != refresh {
                try store.set(rotated, for: SecretAccount.googleRefreshToken)
            }
            remember(tokens)
            return tokens.accessToken
        } catch OAuthFailure.rejected(let code, _) where code == "invalid_grant" {
            try? store.delete(SecretAccount.googleRefreshToken)
            cachedToken = nil
            cachedExpiry = nil
            throw AssistantError.signInExpired(.gemini)
        }
    }

    private func exchange(code: String, verifier: String, redirectURI: String) async throws -> GoogleOAuth.TokenResponse {
        do {
            return try await exchangeOnce(code: code, verifier: verifier, redirectURI: redirectURI)
        } catch OAuthFailure.rejected(let code, let description) {
            throw AssistantError.http(status: 400, message: description ?? code)
        }
    }

    private func exchangeOnce(code: String, verifier: String, redirectURI: String) async throws -> GoogleOAuth.TokenResponse {
        try await postToken(GoogleOAuth.formBody([
            ("client_id", config.clientID),
            ("client_secret", config.clientSecret),
            ("code", code),
            ("code_verifier", verifier),
            ("redirect_uri", redirectURI),
            ("grant_type", "authorization_code"),
        ]))
    }

    private enum OAuthFailure: Error {
        case rejected(String, String?)
    }

    private func postToken(_ body: Data) async throws -> GoogleOAuth.TokenResponse {
        var request = URLRequest(url: GoogleOAuth.tokenEndpoint)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        let span = Trace.span("assistant.token", attributes: ["provider": "gemini"])
        let data: Data
        let status: Int
        do {
            let (d, response) = try await session.data(for: request)
            data = d
            status = (response as? HTTPURLResponse)?.statusCode ?? 0
        } catch {
            span.end(error: AssistantHTTP.spanError(error))
            throw AssistantHTTP.map(error)
        }
        span.end(["http.status_code": .int(status)], error: (200..<300).contains(status) ? nil : "HTTP \(status)")
        guard (200..<300).contains(status) else {
            if let err = try? JSONDecoder().decode(GoogleOAuth.TokenError.self, from: data) {
                if err.error == "invalid_grant" { throw OAuthFailure.rejected(err.error, err.errorDescription) }
                throw AssistantError.http(status: status, message: err.errorDescription ?? err.error)
            }
            throw AssistantError.http(status: status, message: AssistantHTTP.errorMessage(from: data))
        }
        return try GoogleOAuth.decodeTokenResponse(data)
    }
}

// MARK: - Loopback listener

/// A one-shot HTTP listener on 127.0.0.1 (random port) that waits for Google's redirect.
final class LoopbackServer: @unchecked Sendable {
    static let maxRequestBytes = 16 * 1024

    private let expectedState: String
    private let queue = DispatchQueue(label: "io.github.devin-m5706.nook.oauth-loopback")
    private let lock = NSLock()
    private var listener: NWListener?
    private var result: Result<String, Error>?
    private var waiter: CheckedContinuation<String, Error>?

    init(expectedState: String) {
        self.expectedState = expectedState
    }

    /// Start listening; returns the bound port.
    func start() async throws -> UInt16 {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        params.allowLocalEndpointReuse = true
        let listener: NWListener
        do {
            listener = try NWListener(using: params)
        } catch {
            throw AssistantError.network("couldn't open the sign-in listener")
        }
        lock.withLock { self.listener = listener }
        listener.newConnectionHandler = { [weak self] conn in self?.accept(conn) }

        return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<UInt16, Error>) in
            let once = OnceFlag()
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if once.claim() {
                        if let port = listener.port?.rawValue { cont.resume(returning: port) }
                        else { cont.resume(throwing: AssistantError.network("sign-in listener has no port")) }
                    }
                case .failed:
                    if once.claim() { cont.resume(throwing: AssistantError.network("sign-in listener failed")) }
                case .cancelled:
                    if once.claim() { cont.resume(throwing: AssistantError.cancelled) }
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
    }

    /// Wait for the redirect's authorization code.
    func waitForCode(timeout: TimeInterval) async throws -> String {
        let timer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(0, timeout) * 1_000_000_000))
            if !Task.isCancelled { self?.complete(.failure(AssistantError.network("Sign-in timed out"))) }
        }
        defer { timer.cancel() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<String, Error>) in
                lock.lock()
                if let result {
                    lock.unlock()
                    cont.resume(with: result)
                } else {
                    waiter = cont
                    lock.unlock()
                }
            }
        } onCancel: {
            self.complete(.failure(AssistantError.cancelled))
        }
    }

    func cancel() {
        complete(.failure(AssistantError.cancelled))
    }

    func stop() {
        let l = lock.withLock { () -> NWListener? in
            defer { listener = nil }
            return listener
        }
        l?.cancel()
    }

    private func complete(_ r: Result<String, Error>) {
        lock.lock()
        guard result == nil else { lock.unlock(); return }
        result = r
        let w = waiter
        waiter = nil
        lock.unlock()
        w?.resume(with: r)
    }

    private func accept(_ conn: NWConnection) {
        conn.start(queue: queue)
        receive(conn, buffer: Data())
    }

    private func receive(_ conn: NWConnection, buffer: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, isComplete, error in
            guard let self else { conn.cancel(); return }
            var buffer = buffer
            if let data { buffer.append(data) }
            if let end = buffer.firstRange(of: Data("\r\n".utf8)) ?? buffer.firstRange(of: Data("\n".utf8)) {
                let line = String(decoding: buffer[..<end.lowerBound], as: UTF8.self)
                self.handle(requestLine: line, on: conn)
            } else if error != nil || isComplete || buffer.count > Self.maxRequestBytes {
                conn.cancel()
            } else {
                self.receive(conn, buffer: buffer)
            }
        }
    }

    private func handle(requestLine: String, on conn: NWConnection) {
        switch GoogleOAuth.parseCallback(requestLine: requestLine, expectedState: expectedState) {
        case .notCallback:
            reply(conn, status: "404 Not Found", body: "Not found.")
        case .stateMismatch:
            // Possibly forged; refuse it but keep waiting for the real redirect.
            reply(conn, status: "400 Bad Request", body: Self.page("Sign-in request didn't match. Return to Nook and try again."))
        case .error(let code):
            reply(conn, status: "200 OK", body: Self.page("Sign-in was cancelled. You can close this tab."))
            complete(.failure(code == "access_denied" ? AssistantError.cancelled
                                                       : AssistantError.badResponse("sign-in error \(code)")))
        case .code(let code):
            reply(conn, status: "200 OK", body: Self.page("Signed in to Nook. You can close this tab."))
            complete(.success(code))
        }
    }

    static func page(_ message: String) -> String {
        """
        <!DOCTYPE html><html><head><meta charset="utf-8"><title>Nook</title>\
        <style>body{font:16px -apple-system,sans-serif;display:flex;height:90vh;align-items:center;\
        justify-content:center;background:#111;color:#eee}</style></head>\
        <body><p>\(message)</p></body></html>
        """
    }

    private func reply(_ conn: NWConnection, status: String, body: String) {
        let bodyData = Data(body.utf8)
        let head = "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\n"
            + "Content-Length: \(bodyData.count)\r\nConnection: close\r\nCache-Control: no-store\r\n\r\n"
        conn.send(content: Data(head.utf8) + bodyData, isComplete: true, completion: .contentProcessed { _ in
            conn.cancel()
        })
    }
}

/// First caller wins.
private final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func claim() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}
