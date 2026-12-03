import Foundation

/// Rate-limits a stream of values (slider drags) to at most one send per `interval`,
/// always delivering the final value. The first value after a quiet period goes out
/// immediately (leading edge); later ones are merged into one trailing send.
@MainActor
final class Coalescer<Value> {
    private let interval: TimeInterval
    private let send: (Value) -> Void
    private let now: () -> Date
    private var lastSent: Date = .distantPast
    private var pending: Value?
    private var scheduled = false

    init(interval: TimeInterval, now: @escaping () -> Date = Date.init, send: @escaping (Value) -> Void) {
        self.interval = interval
        self.now = now
        self.send = send
    }

    /// True while a value is waiting for its trailing send.
    var hasPending: Bool { pending != nil }

    func submit(_ value: Value) {
        pending = value
        guard !scheduled else { return }
        let wait = interval - now().timeIntervalSince(lastSent)
        if wait <= 0 {
            flush()
        } else {
            scheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.scheduled = false
                    self.flush()
                }
            }
        }
    }

    /// Drop any value not yet sent.
    func cancel() { pending = nil }

    private func flush() {
        guard let value = pending else { return }
        pending = nil
        lastSent = now()
        send(value)
    }
}
