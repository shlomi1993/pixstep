import CoreServices
import Foundation

/// Reports that something inside one of the watched folders changed. The receiver rescans to find out what.
public final class FolderWatcher {
    private var stream: FSEventStreamRef?
    private let queue = DispatchQueue(label: "ViewerCore.FolderWatcher")
    private let folders: Set<String>
    private let onChange: @Sendable () -> Void

    /// - Parameter latency: How long to collect events before reporting them.
    public init?(folders: [URL], latency: TimeInterval = 0.2, onChange: @escaping @Sendable () -> Void) {
        // Events carry resolved paths, such as /private/tmp for /tmp.
        self.folders = Set(folders.map { Self.resolved($0.path) })
        self.onChange = onChange
        var context = FSEventStreamContext()
        context.info = Unmanaged.passUnretained(self).toOpaque()
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            guard let info else { return }
            let watcher = Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue()
            let paths = unsafeBitCast(paths, to: NSArray.self)
            watcher.handle(paths: (0..<count).compactMap { paths[$0] as? String }, flags: (0..<count).map { flags[$0] })
        }
        let flags = kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot
        guard
            let stream = FSEventStreamCreate(
                nil, callback, &context, Array(self.folders) as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency,
                FSEventStreamCreateFlags(flags))
        else { return nil }
        self.stream = stream
        FSEventStreamSetDispatchQueue(stream, queue)
        guard FSEventStreamStart(stream) else {
            stop()
            return nil
        }
    }

    deinit { stop() }

    public func stop() {
        guard let stream else { return }
        self.stream = nil
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }

    private func handle(paths: [String], flags: [FSEventStreamEventFlags]) {
        let always = FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagRootChanged)
        // FSEvents watches whole trees. Only changes directly inside a watched folder matter.
        let relevant = zip(paths, flags).contains { path, flag in
            flag & always != 0 || folders.contains((path as NSString).deletingLastPathComponent) || folders.contains(path)
        }
        if relevant { onChange() }
    }

    private static func resolved(_ path: String) -> String {
        guard let real = realpath(path, nil) else { return path }
        defer { free(real) }
        return String(cString: real)
    }
}
