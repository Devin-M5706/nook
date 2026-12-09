import AppKit
import NookCore
import Observation

/// Owns the assistant behind the Claude page's Gemini and Grok sections: the conversation
/// (`AssistantSession`), the chat client for the chosen provider, dictation (`SpeechInput`) and spoken answers (`SpeechOutput`). Views
/// read its state and call the intents; Settings uses the account methods at the bottom.
///
/// Nothing here runs at launch: no keychain reads, no permission prompts. Credentials are
/// checked when the page or Settings first shows them; the microphone and speech
/// permissions are asked for the first time the user presses talk.
///
/// Never logs or traces what was said or answered; only counts and the provider.
@MainActor
@Observable
final class AssistantModel {
    // MARK: Conversation

    private(set) var session = AssistantSession() {
        didSet {
            if session.isBusy != oldValue.isBusy {
                onActiveChange?(session.isBusy)
                if !session.isBusy { onSettled?() }
            }
        }
    }
    private(set) var provider: AssistantProvider = .gemini
    /// A problem that isn't the provider's: microphone or speech permission, no recognizer.
    private(set) var notice: String?
    /// The one-line typed fallback. Lives here so it survives the island collapsing.
    var typedText = ""
    /// The text field has keyboard focus (set by the view).
    private(set) var isTyping = false
    /// The island's panel is the key window (set by NotchPanel).
    private(set) var panelIsKey = false

    // MARK: Settings (mirrored from SettingsStore by AppDelegate)

    var speakAnswers = true {
        didSet { output?.isMuted = !speakAnswers }
    }
    /// Model ids; blank means the client's default.
    var geminiModel = ""
    var grokModel = ""

    /// Why the talk shortcut doesn't work (Spotlight owns ⌘Space); nil when it does or
    /// it's turned off. Set by AppDelegate.
    var talkShortcutProblem: String?
    /// The talk shortcut is turned on in Settings.
    var talkShortcutEnabled = true

    // MARK: Accounts (checked lazily; nil = not checked yet)

    private(set) var grokKeySaved: Bool?
    private(set) var geminiSignedIn: Bool?
    private(set) var geminiEmail: String?
    private(set) var signingIn = false
    private(set) var signInError: String?
    private(set) var grokKeyError: String?
    private(set) var grokTest: TestState = .idle

    enum TestState: Equatable {
        case idle, running, ok
        case failed(String)
    }

    // MARK: Derived

    var isActive: Bool { session.isBusy }

    var isListening: Bool {
        if case .listening = session.phase { return true }
        return false
    }

    /// The island must not collapse under the user: a turn is in progress, or they're
    /// typing into the field.
    var holdsIslandOpen: Bool { session.isBusy || (isTyping && panelIsKey) }

    /// The header's hint line.
    var talkHint: String {
        if talkShortcutProblem != nil { return "Spotlight has \(HotKey.talkDisplay): click the mic" }
        return talkShortcutEnabled ? "Hold \(HotKey.talkDisplay) to talk" : "Click the mic to talk"
    }

    /// Gemini sign-in has an OAuth client built into this copy.
    var googleSignInConfigured: Bool { signIn?.config.isConfigured ?? false }

    /// Whether the current provider has credentials; nil until checked.
    var isConnected: Bool? {
        switch provider {
        case .grok: return grokKeySaved
        case .gemini:
            guard googleSignInConfigured else { return false }
            return geminiSignedIn
        }
    }

    /// What to show for a provider that isn't connected.
    var notConnectedMessage: String {
        if provider == .gemini && !googleSignInConfigured { return AssistantError.signInNotConfigured.userMessage }
        return AssistantError.notConnected(provider).userMessage
    }

    // MARK: Hooks

    /// Listening / thinking / answering started (true) or ended (false). Set by IslandModel.
    @ObservationIgnored var onActiveChange: ((Bool) -> Void)?
    /// A turn ended or a notice appeared: the island may linger so it can be read.
    @ObservationIgnored var onSettled: (() -> Void)?
    /// The provider was changed from the island (Settings persists it).
    @ObservationIgnored var onProviderChange: ((AssistantProvider) -> Void)?
    /// "Open Settings" from the island.
    @ObservationIgnored var onOpenSettings: (() -> Void)?
    /// The text field was focused: make the island's panel key so it receives typing.
    @ObservationIgnored var onWantsKeyboard: (() -> Void)?
    /// The cursor is over the transcript (HoverTracker then leaves two-finger scrolls alone).
    @ObservationIgnored var transcriptHovered = false

    // MARK: Private

    @ObservationIgnored private let store: SecretStore
    @ObservationIgnored private let signIn: GoogleSignIn?
    @ObservationIgnored private let speechEnabled: Bool
    @ObservationIgnored private let clientFactory: ((AssistantProvider) -> ChatClient?)?
    @ObservationIgnored private var input: SpeechInput?
    @ObservationIgnored private var output: SpeechOutput?
    @ObservationIgnored private var requestTask: Task<Void, Never>?
    @ObservationIgnored private var permissionTask: Task<Void, Never>?
    @ObservationIgnored private var capTask: Task<Void, Never>?
    @ObservationIgnored private var signInTask: Task<Void, Never>?
    @ObservationIgnored private var testTask: Task<Void, Never>?
    /// Talk was pressed and not yet released (push-to-talk) or clicked off (mic button).
    @ObservationIgnored private var wantsToTalk = false
    /// `endTalking` is waiting for the final transcript; a second call must not stop twice.
    @ObservationIgnored private var stopping = false
    /// Bumped whenever a turn starts or is abandoned, so late results from it are dropped.
    @ObservationIgnored private var turn = 0
    @ObservationIgnored private var speakingTurn: Int?
    @ObservationIgnored private let log = TraceLog(category: "assistant")

    /// Longest a recording stays open. Carbon can miss the hotkey's release if a modifier
    /// is let go first, so a recording is never left running.
    static let maxListening: Duration = .seconds(60)

    /// - Parameters:
    ///   - store: where the Grok key lives (the app passes `KeychainStore`).
    ///   - signIn: Google sign-in for Gemini; nil means Gemini is never connected.
    ///   - speech: use the microphone and speak answers. False for snapshots and tests.
    ///   - clientFactory: overrides client construction (tests); nil builds the real ones.
    init(store: SecretStore = InMemorySecretStore(), signIn: GoogleSignIn? = nil, speech: Bool = false,
         clientFactory: ((AssistantProvider) -> ChatClient?)? = nil) {
        self.store = store
        self.signIn = signIn
        self.speechEnabled = speech
        self.clientFactory = clientFactory
    }

    // MARK: Intents

    /// Push-to-talk down, or the mic button. Asks for permission the first time.
    func beginTalking() {
        guard !isListening else { return }
        stopAnswer()
        notice = nil
        wantsToTalk = true
        guard speechEnabled else {
            showNotice("Voice input isn't available here. Type your question instead.")
            return
        }
        let auth = SpeechInput.authorization
        switch auth {
        case .authorized:
            startListening()
        case .notDetermined:
            permissionTask?.cancel()
            permissionTask = Task { [weak self] in
                let result = await SpeechInput.requestAccess()
                guard let self, !Task.isCancelled else { return }
                if result == .authorized {
                    // Push-to-talk released while the prompt was up: wait for the next press.
                    if self.wantsToTalk { self.startListening() }
                } else {
                    self.showNotice(Self.message(for: result))
                }
            }
        default:
            showNotice(Self.message(for: auth))
        }
    }

    /// Push-to-talk up: stop listening and ask what was heard.
    func endTalking() {
        wantsToTalk = false
        guard isListening, !stopping, let input else { return }
        capTask?.cancel()
        stopping = true
        turn += 1
        let myTurn = turn
        Task { [weak self] in
            let text = await input.stop()
            self?.stopping = false
            guard let self, self.turn == myTurn, self.isListening else { return }
            self.ask(text: text)
        }
    }

    /// The mic button: start, or stop and ask.
    func toggleMic() {
        if isListening {
            endTalking()
        } else if wantsToTalk {
            wantsToTalk = false   // waiting on the permission prompt: don't start after it
        } else {
            beginTalking()
        }
    }

    /// Ask a question (typed, or the transcript from `endTalking`). Empty text is a no-op.
    func ask(text: String) {
        if isListening {
            input?.cancel()
            capTask?.cancel()
        }
        wantsToTalk = false
        stopAnswer()
        notice = nil
        guard let messages = session.submit(text) else { return }

        let client: ChatClient
        do {
            client = try makeClient()
        } catch {
            session.fail(Self.assistantError(error))
            return
        }

        turn += 1
        let myTurn = turn
        let speak = speechEnabled
        if speak {
            let out = speechOutput()
            out.isMuted = !speakAnswers
        }
        log.info("question", ["provider": .string(provider.rawValue), "turns": .int(messages.count)])

        requestTask = Task { [weak self] in
            do {
                for try await fragment in client.stream(messages, system: AssistantPrompt.system) {
                    guard let self, self.turn == myTurn else { return }
                    self.session.received(fragment)
                    if speak { self.output?.enqueue(fragment: fragment) }
                }
                guard let self, self.turn == myTurn, !Task.isCancelled else { return }
                if speak, let out = self.output {
                    self.speakingTurn = myTurn
                    out.flush()   // `onFinished` finishes the turn once it's all spoken
                } else {
                    self.session.finish()
                }
            } catch {
                guard let self, self.turn == myTurn else { return }
                self.output?.stop()
                let err = Self.assistantError(error)
                self.log.info("request failed", ["provider": .string(self.provider.rawValue),
                                                 "error": .string(Self.kind(of: err))])
                self.session.fail(err)
            }
        }
    }

    /// Stop whatever is happening: listening, waiting, streaming or speaking. A partial
    /// answer is kept; an unanswered question is dropped.
    func cancel() {
        wantsToTalk = false
        permissionTask?.cancel()
        capTask?.cancel()
        if isListening {
            input?.cancel()
            turn += 1
            session.fail(.cancelled)   // back to idle
        }
        stopAnswer()
    }

    func clearConversation() {
        cancel()
        notice = nil
        session.reset()
    }

    func selectProvider(_ p: AssistantProvider) {
        setProvider(p)
        onProviderChange?(p)
    }

    /// From Settings: change the provider without reporting it back.
    func setProvider(_ p: AssistantProvider) {
        guard p != provider else { return }
        cancel()
        clearFailure()
        provider = p
    }

    func openSettings() { onOpenSettings?() }

    /// The text field gained or lost focus.
    func setTyping(_ typing: Bool) {
        guard typing != isTyping else { return }
        isTyping = typing
        if typing { onWantsKeyboard?() }
    }

    func setPanelKey(_ key: Bool) {
        guard key != panelIsKey else { return }
        panelIsKey = key
    }

    /// Quit or panel teardown: silence everything at once.
    func shutdown() {
        cancel()
        input?.cancel()
        output?.stop()
        signInTask?.cancel()
        testTask?.cancel()
    }

    /// For offline snapshot rendering only: drive the session to a state without any I/O.
    func setPreview(provider: AssistantProvider = .gemini, history: [(question: String, answer: String)] = [],
                    listening partial: String? = nil, asking: String? = nil, answer: String? = nil,
                    error: AssistantError? = nil, connected: Bool? = true) {
        self.provider = provider
        var s = AssistantSession()
        for turn in history {
            _ = s.submit(turn.question)
            s.received(turn.answer)
            s.finish()
        }
        if let asking {
            _ = s.submit(asking)
            if let answer { s.received(answer) }
            if let error { s.fail(error) }
        } else if let partial {
            s.startListening()
            s.heard(partial)
        } else if let error {
            _ = s.submit("?")
            s.fail(error)
        }
        session = s
        grokKeySaved = connected
        geminiSignedIn = connected
    }

    // MARK: Accounts (Settings)

    /// Read whether each provider has credentials. Touches the keychain, so it runs when
    /// the page or Settings is shown rather than at launch.
    func refreshConnection() {
        do {
            grokKeySaved = try store.get(SecretAccount.grokAPIKey)?.isEmpty == false
        } catch {
            grokKeySaved = false
            log.error("keychain read failed", ["error": .string(String(describing: error))])
        }
        guard let signIn, signIn.config.isConfigured else {
            geminiSignedIn = false
            geminiEmail = nil
            return
        }
        Task { [weak self] in
            let signed = await signIn.isSignedIn
            let email = await signIn.email
            self?.geminiSignedIn = signed
            self?.geminiEmail = signed ? email : nil
        }
    }

    /// Check credentials once, the first time they matter.
    func refreshConnectionIfNeeded() {
        if grokKeySaved == nil || geminiSignedIn == nil { refreshConnection() }
    }

    func saveGrokKey(_ key: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            try store.set(trimmed, for: SecretAccount.grokAPIKey)
            grokKeyError = nil
            grokTest = .idle
        } catch {
            grokKeyError = "Couldn't save to the keychain (\(error))."
        }
        refreshConnection()
        clearFailure()
    }

    func removeGrokKey() {
        do {
            try store.delete(SecretAccount.grokAPIKey)
            grokKeyError = nil
        } catch {
            grokKeyError = "Couldn't remove it from the keychain (\(error))."
        }
        grokTest = .idle
        refreshConnection()
    }

    /// Send a one-word prompt with `key` (or the saved key when blank) and report OK or
    /// the provider's error.
    func testGrok(key: String) {
        testTask?.cancel()
        let typed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let store = self.store
        let client = GrokClient(model: grokModel, apiKey: {
            typed.isEmpty ? ((try? store.get(SecretAccount.grokAPIKey)) ?? nil) : typed
        })
        grokTest = .running
        testTask = Task { [weak self] in
            var got = false
            do {
                for try await fragment in client.stream([ChatMessage(role: .user, text: "Reply with the word OK.")],
                                                        system: nil) where !fragment.isEmpty {
                    got = true
                    break
                }
                guard !Task.isCancelled else { return }
                self?.grokTest = got ? .ok : .failed("No answer came back.")
            } catch {
                guard !Task.isCancelled else { return }
                self?.grokTest = .failed(Self.assistantError(error).userMessage)
            }
        }
    }

    func signInToGoogle() {
        guard let signIn, !signingIn else { return }
        signingIn = true
        signInError = nil
        signInTask = Task { [weak self] in
            do {
                try await signIn.signIn(open: { url in
                    DispatchQueue.main.async { NSWorkspace.shared.open(url) }
                })
                self?.clearFailure()
            } catch {
                let err = Self.assistantError(error)
                if err != .cancelled { self?.signInError = err.userMessage }
            }
            self?.signingIn = false
            self?.refreshConnection()
        }
    }

    func cancelGoogleSignIn() {
        guard let signIn else { return }
        Task { await signIn.cancelSignIn() }
    }

    func signOutOfGoogle() {
        guard let signIn else { return }
        Task { [weak self] in
            await signIn.signOut(revoke: true)
            self?.refreshConnection()
        }
    }

    // MARK: Private

    private func startListening() {
        let input = self.input ?? SpeechInput()
        self.input = input
        do {
            try input.start { [weak self] text in self?.session.heard(text) }
        } catch let error as SpeechInput.StartError {
            showNotice(Self.message(for: error))
            return
        } catch {
            showNotice("Couldn't start listening.")
            return
        }
        session.startListening()
        capTask?.cancel()
        capTask = Task { [weak self] in
            try? await Task.sleep(for: Self.maxListening)
            guard !Task.isCancelled else { return }
            self?.endTalking()
        }
    }

    /// Abandon the in-flight request and any speech, settling the session: a partial
    /// answer is kept, a question with no answer yet is dropped.
    private func stopAnswer() {
        requestTask?.cancel()
        requestTask = nil
        output?.stop()
        speakingTurn = nil
        switch session.phase {
        case .thinking, .answering:
            turn += 1
            if session.draft.isEmpty { session.fail(.cancelled) } else { session.finish() }
        default:
            break
        }
    }

    private func speechOutput() -> SpeechOutput {
        if let output { return output }
        let out = SpeechOutput()
        out.isMuted = !speakAnswers
        out.onFinished = { [weak self] in
            guard let self, let t = self.speakingTurn, t == self.turn else { return }
            self.speakingTurn = nil
            self.session.finish()
        }
        output = out
        return out
    }

    private func makeClient() throws -> ChatClient {
        if let clientFactory {
            guard let client = clientFactory(provider) else { throw AssistantError.notConnected(provider) }
            return client
        }
        switch provider {
        case .grok:
            let store = self.store
            return GrokClient(model: grokModel, apiKey: { (try? store.get(SecretAccount.grokAPIKey)) ?? nil })
        case .gemini:
            guard let signIn else { throw AssistantError.notConnected(.gemini) }
            guard signIn.config.isConfigured else { throw AssistantError.signInNotConfigured }
            return GeminiClient(model: geminiModel, quotaProject: signIn.config.quotaProject) {
                try await signIn.accessToken(forceRefresh: $0)
            }
        }
    }

    private func showNotice(_ text: String) {
        wantsToTalk = false
        clearFailure()
        notice = text
        onSettled?()
    }

    /// A failed phase goes back to idle without touching the history (a new attempt, a
    /// fixed connection or a notice replaces the stale error).
    private func clearFailure() {
        guard case .failed = session.phase else { return }
        // One assignment, so observers never see the momentary listening phase.
        var s = session
        s.startListening()
        _ = s.submit("")
        session = s
    }

    private static func assistantError(_ error: Error) -> AssistantError {
        if let e = error as? AssistantError { return e }
        if error is CancellationError { return .cancelled }
        if let e = error as? URLError, e.code == .cancelled { return .cancelled }
        return .network(error.localizedDescription)
    }

    /// A content-free label for logs.
    private static func kind(of error: AssistantError) -> String {
        switch error {
        case .notConnected: return "notConnected"
        case .signInNotConfigured: return "signInNotConfigured"
        case .signInExpired: return "signInExpired"
        case .http(let status, _): return "http \(status)"
        case .refused: return "refused"
        case .badResponse: return "badResponse"
        case .network: return "network"
        case .cancelled: return "cancelled"
        }
    }

    static func message(for auth: SpeechInput.Authorization) -> String {
        switch auth {
        case .authorized, .notDetermined:
            return "Press talk again to start listening."
        case .denied(.microphone):
            return "Nook can't use the microphone. Allow it in System Settings → Privacy & Security → Microphone."
        case .denied(.speechRecognition):
            return "Nook can't use speech recognition. Allow it in System Settings → Privacy & Security → Speech Recognition."
        case .restricted:
            return "Voice input is restricted on this Mac. Type your question instead."
        case .unavailable:
            return "Voice input isn't available in this copy of Nook (run the bundled app). Type instead."
        }
    }

    static func message(for error: SpeechInput.StartError) -> String {
        switch error {
        case .notAuthorized(let auth): return message(for: auth)
        case .recognizerUnavailable: return "Speech recognition isn't available right now. Type instead."
        case .noMicrophone: return "No microphone found."
        case .audioEngine: return "Couldn't start the microphone."
        }
    }
}
