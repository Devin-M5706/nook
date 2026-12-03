import Foundation

/// Incremental reader of `~/.claude/projects/**/*.jsonl`.
///
/// Not thread-safe: the monitor drives it from one serial queue.
///
/// Per file it remembers the inode, how many bytes it has consumed, and any trailing
/// partial line. A scan stats every transcript and reads only what was appended since the
/// last scan, in chunks, so a 70 MB history costs one full read at launch and a few KB
/// per change afterwards. A file whose inode changed or whose size dropped below the
/// consumed offset was replaced or truncated and is read again from the start (the
/// deduper makes re-reading harmless).
///
/// Files untouched for longer than `retention` are never read: their offset is set to
/// their current size, so a later append to one costs only the appended bytes. Entries
/// older than `retention` are dropped, which bounds memory to about a week of usage.
final class UsageScanner {
    struct Stats: Equatable, Sendable {
        var filesSeen = 0
        var filesRead = 0
        var bytesRead = 0
        var linesParsed = 0
        var entries = 0
        var duration: TimeInterval = 0
    }

    private struct FileState {
        var inode: UInt64
        var device: Int32
        /// Bytes of the file read so far (complete lines plus `partial`).
        var readOffset: UInt64
        /// Trailing bytes after the last newline, waiting for the rest of their line.
        var partial: Data
    }

    let projectsDirectory: URL
    let retention: TimeInterval
    private let chunkSize: Int
    private var files: [String: FileState] = [:]
    private var deduper = UsageDeduper()
    private let decoder = JSONDecoder()

    init(projectsDirectory: URL, retention: TimeInterval = 8 * 86_400, chunkSize: Int = 4 << 20) {
        self.projectsDirectory = projectsDirectory
        self.retention = retention
        self.chunkSize = max(1, chunkSize)
    }

    /// Deduplicated entries within the retention window, unordered.
    var entries: [UsageEntry] { deduper.entries }

    var trackedFileCount: Int { files.count }

    /// Brings the in-memory entries up to date with disk. Returns whether the entry set
    /// changed, and what the scan cost.
    @discardableResult
    func scan(now: Date = Date()) -> (changed: Bool, stats: Stats) {
        let started = DispatchTime.now()
        var stats = Stats()
        let cutoff = now.addingTimeInterval(-retention)
        var changed = false
        var seen = Set<String>()

        for path in transcriptPaths() {
            var st = stat()
            guard stat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { continue }
            stats.filesSeen += 1
            seen.insert(path)
            let size = UInt64(max(0, st.st_size))
            let inode = UInt64(st.st_ino)
            let mtime = Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec))

            var state: FileState
            if let known = files[path], known.inode == inode, known.device == st.st_dev, size >= known.readOffset {
                state = known
            } else if files[path] == nil, mtime < cutoff {
                // Too old to matter for aggregation; remember where it ends so a later
                // append is cheap.
                files[path] = FileState(inode: inode, device: st.st_dev, readOffset: size, partial: Data())
                continue
            } else {
                // New, replaced or truncated: read from the start.
                state = FileState(inode: inode, device: st.st_dev, readOffset: 0, partial: Data())
            }

            if size > state.readOffset {
                stats.filesRead += 1
                if read(path: path, upTo: size, state: &state, cutoff: cutoff, stats: &stats) { changed = true }
            }
            files[path] = state
        }

        for path in files.keys where !seen.contains(path) { files[path] = nil }
        if deduper.prune(before: cutoff) { changed = true }

        stats.entries = deduper.count
        stats.duration = Double(DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds) / 1e9
        return (changed, stats)
    }

    // MARK: Internals

    private func transcriptPaths() -> [String] {
        guard let walker = FileManager.default.enumerator(
            at: projectsDirectory, includingPropertiesForKeys: nil, options: [], errorHandler: { _, _ in true }
        ) else { return [] }
        var out: [String] = []
        for case let url as URL in walker where url.pathExtension == "jsonl" {
            out.append(url.path)
        }
        return out
    }

    private func read(path: String, upTo size: UInt64, state: inout FileState, cutoff: Date, stats: inout Stats) -> Bool {
        guard let handle = FileHandle(forReadingAtPath: path) else { return false }
        defer { try? handle.close() }
        do { try handle.seek(toOffset: state.readOffset) } catch { return false }

        var changed = false
        while state.readOffset < size {
            let want = Int(min(UInt64(chunkSize), size - state.readOffset))
            guard let chunk = try? handle.read(upToCount: want), !chunk.isEmpty else { break }
            stats.bytesRead += chunk.count
            let lineBase = state.readOffset - UInt64(state.partial.count)
            state.readOffset += UInt64(chunk.count)
            var buffer = state.partial
            buffer.append(chunk)
            let (consumed, lineChanged) = consumeLines(buffer, baseOffset: lineBase, path: path, cutoff: cutoff, stats: &stats)
            if lineChanged { changed = true }
            state.partial = consumed < buffer.count ? buffer.subdata(in: buffer.startIndex + consumed ..< buffer.endIndex) : Data()
        }

        // A trailing line without its newline may already be complete JSON. Parse it
        // tentatively and keep it as partial; when the newline arrives it parses to the
        // same key, so counting it now never double counts.
        if !state.partial.isEmpty {
            let base = state.readOffset - UInt64(state.partial.count)
            if ingest(line: state.partial, offset: base, path: path, cutoff: cutoff, stats: &stats) { changed = true }
        }
        return changed
    }

    /// Ingests every newline-terminated line in `buffer`. Returns the number of bytes
    /// consumed (through the last newline).
    private func consumeLines(_ buffer: Data, baseOffset: UInt64, path: String, cutoff: Date, stats: inout Stats) -> (Int, Bool) {
        var changed = false
        var lineStarts: [(Int, Int)] = []
        let consumed: Int = buffer.withUnsafeBytes { raw -> Int in
            guard let base = raw.baseAddress else { return 0 }
            var start = 0
            while start < raw.count {
                guard let nl = memchr(base + start, 0x0A, raw.count - start) else { break }
                let end = base.distance(to: UnsafeRawPointer(nl))
                if end > start {
                    let slice = UnsafeRawBufferPointer(start: base + start, count: end - start)
                    if UsageLineParser.mightContainUsage(slice) { lineStarts.append((start, end)) }
                }
                start = end + 1
            }
            return start
        }
        for (start, end) in lineStarts {
            let line = buffer.subdata(in: buffer.startIndex + start ..< buffer.startIndex + end)
            if ingest(line: line, offset: baseOffset + UInt64(start), path: path, cutoff: cutoff, stats: &stats) { changed = true }
        }
        return (consumed, changed)
    }

    private func ingest(line: Data, offset: UInt64, path: String, cutoff: Date, stats: inout Stats) -> Bool {
        stats.linesParsed += 1
        guard let record = UsageLineParser.parse(line, decoder: decoder),
              record.entry.timestamp >= cutoff else { return false }
        let key = record.key ?? "\(path)#\(offset)"
        return deduper.insert(key: key, entry: record.entry)
    }
}
