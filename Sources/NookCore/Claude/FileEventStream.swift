import CoreServices
import Foundation

/// Thin wrapper over an FSEvents stream with file-level events, delivered on a dispatch
/// queue. The handler receives the changed paths (canonical, symlinks resolved) and
/// whether FSEvents asked for a full rescan (dropped events, root changed).
///
/// Create, use and `invalidate()` it on the queue it delivers to, so no callback can run
/// after invalidation.
final class FileEventStream {
    typealias Handler = (_ paths: [String], _ mustRescan: Bool) -> Void

    private var stream: FSEventStreamRef?
    private let handler: Handler

    init?(paths: [String], latency: TimeInterval, queue: DispatchQueue, handler: @escaping Handler) {
        self.handler = handler
        guard !paths.isEmpty else { return nil }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents
                                             | kFSEventStreamCreateFlagWatchRoot)
        let callback: FSEventStreamCallback = { _, info, count, eventPaths, eventFlags, _ in
            guard let info else { return }
            let me = Unmanaged<FileEventStream>.fromOpaque(info).takeUnretainedValue()
            let array = Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue() as NSArray
            var paths: [String] = []
            paths.reserveCapacity(count)
            var rescan = false
            let rescanMask = FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagRootChanged
                                                     | kFSEventStreamEventFlagUserDropped | kFSEventStreamEventFlagKernelDropped)
            for i in 0..<count {
                if let p = array[i] as? String { paths.append(p) }
                if eventFlags[i] & rescanMask != 0 { rescan = true }
            }
            me.handler(paths, rescan)
        }
        guard let s = FSEventStreamCreate(kCFAllocatorDefault, callback, &context, paths as CFArray,
                                          FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency, flags) else {
            return nil
        }
        FSEventStreamSetDispatchQueue(s, queue)
        guard FSEventStreamStart(s) else {
            FSEventStreamInvalidate(s)
            FSEventStreamRelease(s)
            return nil
        }
        stream = s
    }

    func invalidate() {
        guard let s = stream else { return }
        stream = nil
        FSEventStreamStop(s)
        FSEventStreamInvalidate(s)
        FSEventStreamRelease(s)
    }

    deinit { invalidate() }
}

/// `realpath(3)`, so paths compare equal to what FSEvents reports (e.g. `/private/var`
/// rather than `/var`). Returns the input unchanged if it doesn't exist.
func canonicalPath(_ path: String) -> String {
    guard let resolved = realpath(path, nil) else { return path }
    defer { free(resolved) }
    return String(cString: resolved)
}
