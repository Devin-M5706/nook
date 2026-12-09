import Foundation

/// Which assistant answers. Claude is deliberately absent: the Claude page shows Claude Code
/// usage and stays that way.
public enum AssistantProvider: String, CaseIterable, Codable, Equatable, Sendable {
    case gemini, grok

    public var displayName: String {
        switch self {
        case .gemini: return "Gemini"
        case .grok: return "Grok"
        }
    }
}

public enum ChatRole: String, Codable, Equatable, Sendable {
    case user, assistant
}

public struct ChatMessage: Codable, Equatable, Sendable {
    public var role: ChatRole
    public var text: String

    public init(role: ChatRole, text: String) {
        self.role = role
        self.text = text
    }
}

/// Every way a request can fail, said plainly. The UI shows these as they are; nothing
/// falls back to another provider or a guessed answer.
public enum AssistantError: Error, Equatable, Sendable {
    /// No API key (Grok) or no sign-in (Gemini).
    case notConnected(AssistantProvider)
    /// Gemini sign-in can't start because no OAuth client ID was built into this copy.
    case signInNotConfigured
    /// The refresh token was rejected; the user has to sign in again.
    case signInExpired(AssistantProvider)
    /// Non-2xx response. `message` is the provider's own error text when it sent one.
    case http(status: Int, message: String?)
    /// The provider declined to answer (safety block, refusal).
    case refused(reason: String?)
    /// A response we couldn't parse.
    case badResponse(String)
    case network(String)
    case cancelled

    public var userMessage: String {
        switch self {
        case .notConnected(let p):
            return p == .gemini ? "Sign in to Gemini in Settings." : "Add a \(p.displayName) API key in Settings."
        case .signInNotConfigured: return "Gemini sign-in isn't configured in this build."
        case .signInExpired(let p): return "\(p.displayName) sign-in expired. Sign in again in Settings."
        case .http(let status, let message):
            if let message, !message.isEmpty { return "Error \(status): \(message)" }
            return "Error \(status)."
        case .refused(let reason): return reason.map { "Declined: \($0)" } ?? "The assistant declined to answer."
        case .badResponse(let what): return "Unexpected response: \(what)"
        case .network(let what): return "Network error: \(what)"
        case .cancelled: return "Cancelled."
        }
    }
}

/// Streams the answer to a conversation as text fragments, in order.
public protocol ChatClient: Sendable {
    var provider: AssistantProvider { get }
    func stream(_ messages: [ChatMessage], system: String?) -> AsyncThrowingStream<String, Error>
}

/// The system prompt every provider gets. Answers are spoken, so short and plain.
public enum AssistantPrompt {
    public static let system = """
    You are a voice assistant in a Mac's menu-bar notch. The user speaks; your reply is read \
    aloud and shown in a small panel. Answer directly in a few sentences of plain text: no \
    markdown, lists, headings or code blocks unless the user asks for code. If you don't \
    know or can't do something, say so.
    """
}

/// The conversation's state machine. Pure: the model feeds it events and renders `phase`.
public struct AssistantSession: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        case idle
        case listening(partial: String)
        case thinking
        /// Answer arriving and/or being read aloud.
        case answering
        case failed(AssistantError)
    }

    public private(set) var phase: Phase = .idle
    public private(set) var history: [ChatMessage] = []
    /// The answer streaming in right now; moved into `history` on `finish`.
    public private(set) var draft: String = ""
    /// Turns kept as context (user + assistant pairs count as two).
    public let maxHistory: Int

    public init(maxHistory: Int = 12) {
        self.maxHistory = maxHistory
    }

    public var isBusy: Bool {
        switch phase {
        case .listening, .thinking, .answering: return true
        case .idle, .failed: return false
        }
    }

    public mutating func startListening() {
        draft = ""
        phase = .listening(partial: "")
    }

    public mutating func heard(_ partial: String) {
        guard case .listening = phase else { return }
        phase = .listening(partial: partial)
    }

    /// Submit a question (spoken or typed). Returns the messages to send, or nil if the
    /// text is empty, in which case the session goes back to idle.
    public mutating func submit(_ text: String) -> [ChatMessage]? {
        let question = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else {
            phase = .idle
            return nil
        }
        history.append(ChatMessage(role: .user, text: question))
        trim()
        draft = ""
        phase = .thinking
        return history
    }

    public mutating func received(_ fragment: String) {
        switch phase {
        case .thinking, .answering:
            draft += fragment
            phase = .answering
        default:
            return
        }
    }

    public mutating func finish() {
        guard phase == .thinking || phase == .answering else { return }
        if !draft.isEmpty {
            history.append(ChatMessage(role: .assistant, text: draft))
            trim()
        } else {
            dropDanglingQuestion()
        }
        phase = .idle
    }

    public mutating func fail(_ error: AssistantError) {
        // A question with no answer would make the next request start with two user turns.
        dropDanglingQuestion()
        draft = ""
        phase = error == .cancelled ? .idle : .failed(error)
    }

    public mutating func reset() {
        self = AssistantSession(maxHistory: maxHistory)
    }

    private mutating func dropDanglingQuestion() {
        if history.last?.role == .user { history.removeLast() }
    }

    private mutating func trim() {
        guard history.count > maxHistory else { return }
        history.removeFirst(history.count - maxHistory)
        // Never start the context on an assistant turn.
        while history.first?.role == .assistant { history.removeFirst() }
    }
}
