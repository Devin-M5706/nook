import AVFoundation
import NookCore

/// Reads a streamed answer aloud a sentence at a time, so speech starts before the answer
/// finishes arriving.
///
/// Feed text with `enqueue(fragment:)` as it streams, call `flush()` when the stream ends,
/// and `onFinished` fires once everything queued has been spoken. `stop()` cuts speech off
/// at once and does not fire `onFinished` (the caller already knows it stopped).
///
/// Main thread only. Never logs the text it speaks.
@MainActor
final class SpeechOutput: NSObject {
    /// When true nothing is spoken: muting cuts off current speech and drops buffered text,
    /// while `flush()` still ends the turn and fires `onFinished`.
    var isMuted = false {
        didSet {
            guard isMuted, !oldValue else { return }
            cutOff()
            finishIfDrained()
        }
    }

    /// Fires on the main thread after `flush()` once every queued sentence has finished
    /// (immediately from `flush()` if nothing is left to say, or when muted).
    var onFinished: (() -> Void)?

    /// Speaking or holding sentences still to speak.
    var isSpeaking: Bool { !outstanding.isEmpty }

    private let synth = AVSpeechSynthesizer()
    private var chunker = SentenceChunker()
    /// Tags of utterances handed to the synthesizer and not yet finished. Tags, not object
    /// identities: a cut-off utterance can be freed and its address reused before its
    /// cancel callback arrives.
    private var outstanding: Set<Int> = []
    private var nextTag = 0
    /// `flush()` was called; fire `onFinished` once `outstanding` empties.
    private var awaitingFinish = false
    private let log = TraceLog(category: "assistant")

    override init() {
        super.init()
        synth.delegate = self
    }

    /// Buffers `fragment` and speaks any sentences it completes.
    func enqueue(fragment: String) {
        let sentences = chunker.feed(fragment)
        guard !isMuted else { chunker.reset(); return }
        sentences.forEach(speak)
    }

    /// The stream ended: speaks whatever is left, then `onFinished` fires when done.
    func flush() {
        if let rest = chunker.flush(), !isMuted { speak(rest) }
        awaitingFinish = true
        finishIfDrained()
    }

    /// Stops immediately, drops everything queued and buffered. `onFinished` does not fire.
    func stop() {
        awaitingFinish = false
        cutOff()
    }

    // MARK: Private

    private func speak(_ sentence: String) {
        nextTag += 1
        let utterance = TaggedUtterance(string: sentence, tag: nextTag)
        utterance.voice = AVSpeechSynthesisVoice(language: AVSpeechSynthesisVoice.currentLanguageCode())
        outstanding.insert(nextTag)
        synth.speak(utterance)
    }

    private func cutOff() {
        chunker.reset()
        // Forget the utterances first so the delegate's cancel callbacks are ignored.
        let hadSpeech = !outstanding.isEmpty
        outstanding.removeAll()
        if synth.isSpeaking || hadSpeech {
            synth.stopSpeaking(at: .immediate)
            log.debug("speech cut off")
        }
    }

    private func finishIfDrained() {
        guard awaitingFinish, outstanding.isEmpty else { return }
        awaitingFinish = false
        onFinished?()
    }

    fileprivate func utteranceEnded(_ tag: Int) {
        guard outstanding.remove(tag) != nil else { return }   // stale: cut off earlier
        finishIfDrained()
    }
}

extension SpeechOutput: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                                       didFinish utterance: AVSpeechUtterance) {
        guard let tag = (utterance as? TaggedUtterance)?.tag else { return }
        Task { @MainActor [weak self] in self?.utteranceEnded(tag) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                                       didCancel utterance: AVSpeechUtterance) {
        guard let tag = (utterance as? TaggedUtterance)?.tag else { return }
        Task { @MainActor [weak self] in self?.utteranceEnded(tag) }
    }
}

/// An utterance that carries the tag `SpeechOutput` tracks it by.
private final class TaggedUtterance: AVSpeechUtterance {
    let tag: Int

    init(string: String, tag: Int) {
        self.tag = tag
        super.init(string: string)
    }

    required init?(coder: NSCoder) {
        self.tag = 0
        super.init(coder: coder)
    }
}
