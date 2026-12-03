import Foundation

/// Runs AppleScript on ONE dedicated serial queue. NSAppleScript is not thread-safe, so
/// every compile and execute happens on `queue`, never on the main thread.
///
/// Fixed scripts are compiled once and cached; parameterised ones (seek, volume) are
/// compiled per call so the cache can't grow without bound.
final class AppleScriptRunner: @unchecked Sendable {
    enum Failure: Error, Equatable {
        /// errAEEventNotPermitted: the user denied Automation for Spotify.
        case notPermitted
        case compile(Int, String)
        case execute(Int, String)
    }

    static let errAEEventNotPermitted = -1743

    private let queue = DispatchQueue(label: "io.github.devin-m5706.nook.applescript", qos: .userInitiated)
    /// Only touched on `queue`.
    private var compiled: [String: NSAppleScript] = [:]

    /// Run `source` on the script queue and deliver the result on the main actor.
    func run(_ source: String, cache: Bool,
             completion: @escaping @MainActor (Result<String, Failure>) -> Void) {
        queue.async { [self] in
            let result = execute(source, cache: cache)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { completion(result) }
            }
        }
    }

    private func execute(_ source: String, cache: Bool) -> Result<String, Failure> {
        let script: NSAppleScript
        if cache, let s = compiled[source] {
            script = s
        } else {
            guard let s = NSAppleScript(source: source) else {
                return .failure(.compile(0, "NSAppleScript init failed"))
            }
            var err: NSDictionary?
            if !s.compileAndReturnError(&err) {
                return .failure(Self.failure(err, compile: true))
            }
            if cache { compiled[source] = s }
            script = s
        }
        var err: NSDictionary?
        let descriptor = script.executeAndReturnError(&err)
        if let err { return .failure(Self.failure(err, compile: false)) }
        return .success(descriptor.stringValue ?? "")
    }

    private static func failure(_ info: NSDictionary?, compile: Bool) -> Failure {
        let code = (info?[NSAppleScript.errorNumber] as? NSNumber)?.intValue ?? 0
        let message = info?[NSAppleScript.errorMessage] as? String ?? "unknown"
        if code == errAEEventNotPermitted { return .notPermitted }
        return compile ? .compile(code, message) : .execute(code, message)
    }
}
