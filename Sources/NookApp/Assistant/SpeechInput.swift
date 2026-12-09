import AVFoundation
import NookCore
import Speech

/// Push-to-talk dictation: `start` when the talk key goes down, `stop` when it comes up.
///
/// Audio comes from `AVAudioEngine`'s input node and goes to `SFSpeechRecognizer`, on this
/// Mac when the recognizer supports it. Main thread only; every callback arrives on the
/// main thread. Never logs what was said.
@MainActor
final class SpeechInput {
    enum Permission: Equatable, Sendable {
        case microphone, speechRecognition
    }

    enum Authorization: Equatable, Sendable {
        case authorized
        /// The user hasn't been asked yet (only from `authorization`, never from a request).
        case notDetermined
        /// The user said no to this permission; they can change it in System Settings.
        case denied(Permission)
        /// A device policy (MDM, parental controls) forbids it.
        case restricted
        /// This copy can't ask at all: no usage description in Info.plist (an unbundled
        /// `swift run` binary), or no speech recognizer for any usable language.
        case unavailable
    }

    enum StartError: Error, Equatable {
        case notAuthorized(Authorization)
        case recognizerUnavailable
        case noMicrophone
        case audioEngine(String)
    }

    /// Whether a session is open (between a successful `start` and `stop`/`cancel`).
    private(set) var isRunning = false

    private var engine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    /// Bumped on every start/stop/cancel so results from an old session are dropped.
    private var generation = 0
    private var lastText = ""
    private var gotFinal = false
    private var onPartial: ((String) -> Void)?
    private var finalWaiter: CheckedContinuation<Void, Never>?
    private let log = TraceLog(category: "assistant")

    /// How long `stop()` waits for the recognizer's final result before settling for the
    /// last partial.
    static let finalResultTimeout: Duration = .milliseconds(1500)

    init() {}

    // MARK: Permissions

    /// The current state of both permissions, without prompting.
    static var authorization: Authorization {
        guard hasUsageDescriptions else { return .unavailable }
        switch SFSpeechRecognizer.authorizationStatus() {
        case .denied: return .denied(.speechRecognition)
        case .restricted: return .restricted
        case .notDetermined: return .notDetermined
        case .authorized: break
        @unknown default: return .unavailable
        }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .denied: return .denied(.microphone)
        case .restricted: return .restricted
        case .notDetermined: return .notDetermined
        case .authorized: return .authorized
        @unknown default: return .unavailable
        }
    }

    /// Asks for speech recognition, then the microphone, prompting only for what hasn't
    /// been decided. True only if both are granted.
    static func requestAuthorization() async -> Bool {
        await requestAccess() == .authorized
    }

    /// Like `requestAuthorization()`, but says which permission is missing.
    static func requestAccess() async -> Authorization {
        // Without the Info.plist strings TCC kills the process instead of asking.
        guard hasUsageDescriptions else { return .unavailable }

        let speech: SFSpeechRecognizerAuthorizationStatus = await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0) }
        }
        switch speech {
        case .authorized: break
        case .denied, .notDetermined: return .denied(.speechRecognition)
        case .restricted: return .restricted
        @unknown default: return .unavailable
        }

        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return .authorized
        case .denied: return .denied(.microphone)
        case .restricted: return .restricted
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .audio) ? .authorized : .denied(.microphone)
        @unknown default: return .unavailable
        }
    }

    private static var hasUsageDescriptions: Bool {
        let info = Bundle.main
        return info.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") != nil
            && info.object(forInfoDictionaryKey: "NSSpeechRecognitionUsageDescription") != nil
    }

    // MARK: Session

    /// Starts listening. `onPartial` gets the whole transcript so far (not a delta) each
    /// time recognition revises it, on the main thread, until `stop` or `cancel`.
    ///
    /// Does not prompt: call `requestAuthorization()` first. A session already running is
    /// cancelled. Throws without leaving anything running.
    func start(onPartial: @escaping (String) -> Void) throws {
        cancel()

        let auth = Self.authorization
        guard auth == .authorized else { throw StartError.notAuthorized(auth) }
        guard let recognizer = Self.makeRecognizer(), recognizer.isAvailable else {
            throw StartError.recognizerUnavailable
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }

        // A fresh engine per session picks up the current default input device.
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw StartError.noMicrophone }
        input.installTap(onBus: 0, bufferSize: 1024, format: format, block: Self.tapBlock(request))
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            log.error("audio engine failed to start", ["error": .string(String(describing: error))])
            throw StartError.audioEngine(error.localizedDescription)
        }

        generation += 1
        self.engine = engine
        self.request = request
        self.onPartial = onPartial
        lastText = ""
        gotFinal = false
        isRunning = true
        task = recognizer.recognitionTask(with: request,
                                          resultHandler: Self.resultHandler(self, generation: generation))
        log.info("listening", ["onDevice": .bool(request.requiresOnDeviceRecognition)])
    }

    /// Stops listening and returns the final transcript: the recognizer's final result if it
    /// arrives within `finalResultTimeout`, else the last partial. "" if nothing was heard
    /// or no session was running. `onPartial` is not called after this returns.
    func stop() async -> String {
        guard isRunning else { return "" }
        let session = generation
        stopAudio()
        request?.endAudio()

        if !gotFinal {
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                finalWaiter = cont
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: Self.finalResultTimeout)
                    // Only this session's waiter: a later session may be waiting by now.
                    guard let self, self.generation == session else { return }
                    self.resumeWaiter()
                }
            }
        }

        // A cancel() or new start() during the wait already tore this session down.
        guard generation == session else { return "" }
        let text = lastText.trimmingCharacters(in: .whitespacesAndNewlines)
        log.info("listening stopped", ["final": .bool(gotFinal), "chars": .int(text.count)])
        teardown()
        return text
    }

    /// Stops listening and throws the transcript away. Safe to call at any time.
    func cancel() {
        stopAudio()
        teardown()
    }

    // MARK: Private

    private static func makeRecognizer() -> SFSpeechRecognizer? {
        if let r = SFSpeechRecognizer(locale: Locale.current) { return r }
        return SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    }

    /// Stops the engine and removes the tap; a tap left installed crashes the next
    /// `installTap` on the same node.
    private func stopAudio() {
        guard let engine else { return }
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        self.engine = nil
    }

    private func teardown() {
        generation += 1
        task?.cancel()
        task = nil
        request = nil
        onPartial = nil
        isRunning = false
        resumeWaiter()
    }

    private func resumeWaiter() {
        finalWaiter?.resume()
        finalWaiter = nil
    }

    private func handle(text: String?, isFinal: Bool, failed: Bool, generation: Int) {
        guard generation == self.generation, isRunning else { return }
        if let text {
            lastText = text
            if finalWaiter == nil { onPartial?(text) }
        }
        if isFinal || failed {
            // "No speech detected" and similar end the task too; keep what we have.
            gotFinal = true
            resumeWaiter()
        }
    }

    // Built outside the main actor: the tap runs on the audio render thread and the result
    // handler on a Speech framework queue.

    private nonisolated static func tapBlock(_ request: SFSpeechAudioBufferRecognitionRequest)
        -> AVAudioNodeTapBlock {
        { buffer, _ in request.append(buffer) }
    }

    private nonisolated static func resultHandler(_ owner: SpeechInput, generation: Int)
        -> (SFSpeechRecognitionResult?, Error?) -> Void {
        { [weak owner] result, error in
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            let failed = error != nil
            Task { @MainActor in
                owner?.handle(text: text, isFinal: isFinal, failed: failed, generation: generation)
            }
        }
    }
}
