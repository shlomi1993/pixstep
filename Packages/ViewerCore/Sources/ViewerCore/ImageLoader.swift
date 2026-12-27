import Foundation

/// Decodes pictures in the background, in the order they matter: the one on screen first, then its neighbors.
public final class ImageLoader: @unchecked Sendable {
    public enum Event: Sendable {
        /// A small stand-in to show while the real picture is decoded.
        case preview(DecodedImage)
        case finished(Result<DecodedImage, DecodeError>)
    }

    public typealias Decode = @Sendable (ImageItem) throws -> DecodedImage
    public typealias Preview = @Sendable (ImageItem) -> DecodedImage?
    public typealias Handler = @Sendable (Event) -> Void

    /// Cancels the interest in one picture. The decode itself is dropped only if nobody else wants it.
    public final class Request: Sendable {
        private let onCancel: @Sendable () -> Void
        init(_ onCancel: @escaping @Sendable () -> Void) { self.onCancel = onCancel }
        public func cancel() { onCancel() }
    }

    private final class Job {
        let item: ImageItem
        var operation: Operation?
        var waiters: [Int: Handler] = [:]
        var hasStarted = false
        init(_ item: ImageItem) { self.item = item }
    }

    private struct State {
        var jobs: [ImageItem.Version: Job] = [:]
        /// What each window wants loaded in advance.
        var wanted: [Int: Set<ImageItem.Version>] = [:]
        var nextID = 0
    }

    public let cache: ImageCache
    private let decode: Decode
    private let preview: Preview?
    private let callbackQueue: DispatchQueue
    private let urgent = OperationQueue()
    private let background = OperationQueue()
    /// iCloud files that are not on this Mac. They may take minutes, and must not hold up the ones that are here.
    private let downloads = OperationQueue()
    private let state = Locked(State())

    /// - Parameter preview: Asked for a stand-in before pictures the user is waiting for are decoded.
    public init(
        cache: ImageCache = ImageCache(), prefetchWorkers: Int = min(4, max(2, ProcessInfo.processInfo.activeProcessorCount / 2)),
        callbackQueue: DispatchQueue = .main, preview: Preview? = nil, decode: @escaping Decode
    ) {
        self.cache = cache
        self.decode = decode
        self.preview = preview
        self.callbackQueue = callbackQueue
        urgent.maxConcurrentOperationCount = 2
        urgent.qualityOfService = .userInteractive
        background.maxConcurrentOperationCount = prefetchWorkers
        background.qualityOfService = .userInitiated
        downloads.maxConcurrentOperationCount = 8
        downloads.qualityOfService = .userInitiated
    }

    /// A picture that is ready to show. Failures do not count: a file that is still being written may be complete by now, and
    /// macOS does not say so until its writer closes it.
    public func cached(_ item: ImageItem) -> DecodedImage? {
        if case .image(let image) = cache.entry(for: item.version) { return image }
        return nil
    }

    /// Loads a picture the user is waiting for. The handler runs on the callback queue.
    @discardableResult
    public func load(_ item: ImageItem, handler: @escaping Handler) -> Request {
        let key = item.version
        if let image = cached(item) {
            callbackQueue.async { handler(.finished(.success(image))) }
            return Request {}
        }
        let id = state.withLock { state -> Int in
            state.nextID += 1
            let job = state.jobs[key] ?? Job(item)
            job.waiters[state.nextID] = handler
            state.jobs[key] = job
            if !job.hasStarted {
                // New, or waiting in the background queue: move it to the front.
                job.operation?.cancel()
                enqueue(job, on: item.isDataless ? downloads : urgent)
            }
            return state.nextID
        }
        return Request { [weak self] in self?.cancel(id, key: key) }
    }

    /// Replaces what a window wants in advance. Anything queued that nobody wants any more is dropped.
    public func prefetch(_ items: [ImageItem], owner: Int) {
        let items = items.filter { !$0.isDataless }
        state.withLock { state in
            state.wanted[owner] = items.isEmpty ? nil : Set(items.map(\.version))
            for job in state.jobs.values { dropIfUnwanted(job, &state) }
            for item in items where state.jobs[item.version] == nil && !cache.contains(item.version) {
                let job = Job(item)
                state.jobs[item.version] = job
                enqueue(job, on: background)
            }
        }
    }

    /// Pictures being decoded or waiting for it.
    public var pendingCount: Int { state.withLock { $0.jobs.count } }

    public func waitUntilIdle() {
        urgent.waitUntilAllOperationsAreFinished()
        background.waitUntilAllOperationsAreFinished()
        downloads.waitUntilAllOperationsAreFinished()
    }

    private func cancel(_ id: Int, key: ImageItem.Version) {
        state.withLock { state in
            guard let job = state.jobs[key] else { return }
            job.waiters[id] = nil
            dropIfUnwanted(job, &state)
        }
    }

    private func dropIfUnwanted(_ job: Job, _ state: inout State) {
        let key = job.item.version
        guard !job.hasStarted, job.waiters.isEmpty, !state.wanted.values.contains(where: { $0.contains(key) }) else { return }
        job.operation?.cancel()
        state.jobs[key] = nil
    }

    private func enqueue(_ job: Job, on queue: OperationQueue) {
        let operation = BlockOperation()
        operation.addExecutionBlock { [weak self, unowned operation] in self?.run(job, operation) }
        job.operation = operation
        queue.addOperation(operation)
    }

    private func run(_ job: Job, _ operation: Operation) {
        let isWaitedFor = state.withLock { _ -> Bool? in
            // The job may have moved to the other queue between being scheduled and starting.
            guard !operation.isCancelled, job.operation === operation, !job.hasStarted else { return nil }
            job.hasStarted = true
            return !job.waiters.isEmpty
        }
        guard let isWaitedFor else { return }
        if isWaitedFor, let standIn = preview?(job.item) { send(.preview(standIn), to: state.withLock { _ in Array(job.waiters.values) }) }

        let entry: ImageCache.Entry
        do { entry = .image(try decode(job.item)) } catch { entry = .failure(error as? DecodeError ?? .unreadable) }
        cache.insert(entry, for: job.item.version)
        let waiters = state.withLock { state -> [Handler] in
            state.jobs[job.item.version] = nil
            return Array(job.waiters.values)
        }
        send(.finished(entry.result), to: waiters)
    }

    private func send(_ event: Event, to handlers: [Handler]) {
        guard !handlers.isEmpty else { return }
        callbackQueue.async { handlers.forEach { $0(event) } }
    }
}

extension ImageCache.Entry {
    public var result: Result<DecodedImage, DecodeError> {
        switch self {
        case .image(let image): return .success(image)
        case .failure(let error): return .failure(error)
        }
    }
}
