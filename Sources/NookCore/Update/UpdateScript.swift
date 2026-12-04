import Foundation

/// The shell script that swaps the app once Nook has quit. Pure text generation so it
/// can be tested; UpdateController writes it to a temp dir and runs it with /bin/sh.
public enum UpdateScript {
    public static let lsregister = "/System/Library/Frameworks/CoreServices.framework/Frameworks/"
        + "LaunchServices.framework/Support/lsregister"

    /// - Parameters:
    ///   - pid: the running Nook; the script waits (up to ~20 s) for it to exit.
    ///   - source: the verified new `Nook.app` (inside `workDir`).
    ///   - destination: the installed app to replace, e.g. `/Applications/Nook.app`.
    ///   - workDir: deleted at the end. nil keeps everything.
    public static func make(pid: Int32, source: URL, destination: URL, workDir: URL? = nil) -> String {
        let src = quote(source.path)
        let dest = quote(destination.path)
        let staged = quote(destination.path + ".new")
        let old = quote(destination.path + ".old")
        var lines = [
            "#!/bin/sh",
            "# Nook updater: replaces the app after Nook quits, then relaunches it.",
            "i=0",
            "while kill -0 \(pid) 2>/dev/null && [ \"$i\" -lt 100 ]; do sleep 0.2; i=$((i+1)); done",
            "rm -rf \(staged) \(old)",
            "/usr/bin/ditto \(src) \(staged) || { rm -rf \(staged); /usr/bin/open \(dest); exit 1; }",
            "if [ -e \(dest) ]; then mv \(dest) \(old) || { rm -rf \(staged); /usr/bin/open \(dest); exit 1; }; fi",
            "mv \(staged) \(dest) || { mv \(old) \(dest); /usr/bin/open \(dest); exit 1; }",
            "rm -rf \(old)",
            "/usr/bin/xattr -dr com.apple.quarantine \(dest) 2>/dev/null",
            "/usr/bin/touch \(dest)",
            "\(quote(lsregister)) -f \(dest) 2>/dev/null",
            "/usr/bin/open \(dest)",
        ]
        if let workDir { lines.append("rm -rf \(quote(workDir.path))") }
        lines.append("exit 0")
        return lines.joined(separator: "\n") + "\n"
    }

    /// Single-quotes `s` for /bin/sh: safe for spaces, colons, `$`, backticks and quotes.
    public static func quote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
