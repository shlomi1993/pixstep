import AppKit
import Combine
import ViewerCore

/// Everything one window shows, and the rules for moving between pictures.
@MainActor
final class ViewerModel: ObservableObject {
    enum Phase {
        /// Nothing was opened, or nothing is left.
        case empty
        case loading
        case image(DecodedImage)
        case failed(DecodeError)
    }

    enum Banner: Equatable {
        /// macOS did not let us read the folder.
        case folderDenied(URL)
        case notice(String)
    }

    private static var lastID = 0
    let id: Int
    let undoManager = UndoManager()
    let playback = Playback()
    weak var canvas: CanvasView?

    /// Called at once when another file becomes current, or the current one is renamed.
    var onCurrentChange: ((ImageItem?) -> Void)?

    @Published private(set) var playlist = Playlist(items: [], source: .selection) {
        didSet { if oldValue.current?.version != playlist.current?.version { onCurrentChange?(playlist.current) } }
    }
    @Published private(set) var phase: Phase = .empty
    @Published private(set) var isIndexing = false
    @Published private(set) var sortOrder = PictureOrder()
    @Published private(set) var viewport = Viewport(imageSize: .zero, viewSize: .zero)
    @Published var banner: Banner?
    /// Whether the window has the controls for playing. They appear with the first frame, or a moment before.
    @Published private(set) var showsPlayback = false
    /// Pages in the current file, counted when it was read.
    @Published private(set) var pageCount = 1
    /// The page on screen, counted from 0.
    @Published private(set) var page = 0 { didSet { if page != oldValue { onCurrentChange?(current) } } }
    /// Set during a slide show. A video that finishes loading behind it must not play.
    var isBehindSlideshow = false { didSet { if isBehindSlideshow { playback.pause() } } }
    /// Quarter turns clockwise that are only on screen so far.
    @Published private(set) var turns = 0

    private var request: ImageLoader.Request?
    private var watcher: FolderWatcher?
    private var movingForward = true
    /// Steps asked for before the folder was read.
    private var stepsWaiting = 0
    private var needsAnotherIndex = false
    private var indexGeneration = 0
    /// Rotations being written, by path, with the turns of each page. Saves run one after another, so several for one file add up.
    private var saving: [String: (turns: [Int: Int], writes: Int)] = [:]
    private var slowLoad: DispatchWorkItem?
    private let datesTaken = DateTakenIndex()
    private static let folderQueue = DispatchQueue(label: "Pixstep.folders", qos: .userInitiated, attributes: .concurrent)
    /// Serial, so that two changes to one file never overlap.
    private static let fileQueue = DispatchQueue(label: "Pixstep.files", qos: .userInitiated)

    init() {
        Self.lastID += 1
        id = Self.lastID
        playback.onFailure = { [weak self] in
            guard let self, let item = self.current else { return }
            self.banner = .notice("“\(item.name)” can’t be played to the end. The file may be damaged.")
        }
    }

    /// The current file, at the page on screen.
    var current: ImageItem? { playlist.current?.at(page: page) }
    var image: DecodedImage? {
        if case .image(let image) = phase { return image }
        return nil
    }
    var isVideo: Bool { image?.video != nil }

    // MARK: Opening

    func open(_ urls: [URL]) {
        guard let first = urls.first else { return }
        saveRotation()
        request?.cancel()
        stepsWaiting = 0
        banner = nil
        indexGeneration += 1
        needsAnotherIndex = false
        isIndexing = false
        undoManager.removeAllActions()

        let source: Playlist.Source
        var items: [ImageItem] = []
        if urls.count == 1 {
            if FolderScanner.isFolder(first) {
                source = .folder(first)
            } else {
                source = .folder(first.deletingLastPathComponent())
                items = [Self.item(first)]
            }
        } else {
            source = .selection
            items = urls.flatMap { FolderScanner.isFolder($0) ? (try? FolderScanner.scan($0)) ?? [] : [Self.item($0)] }
        }
        if case .folder(let folder) = source { sortOrder = Preferences.sorting.order(for: folder) } else { sortOrder = Preferences.sorting.defaultOrder }
        if case .selection = source { items = SortEngine.sorted(items, by: sortOrder) }
        playlist = Playlist(items: items, source: source, wraps: Preferences.wraps)

        // The picture comes first. The folder is read in the background, because macOS may stop to ask for permission.
        if items.isEmpty { phase = .loading } else { showCurrent() }
        watchFolders()
        index()
    }

    /// A file that cannot be examined still gets an item, so the window can say what is wrong with it.
    private static func item(_ url: URL) -> ImageItem { (try? FolderScanner.item(for: url)) ?? ImageItem(url: url) }

    private func watchFolders() {
        let folders: Set<URL>
        switch playlist.source {
        case .folder(let folder): folders = [folder]
        case .selection: folders = Set(playlist.items.map { $0.url.deletingLastPathComponent() })
        }
        watcher = FolderWatcher(folders: Array(folders)) { [weak self] in
            Task { @MainActor in self?.index() }
        }
    }

    // MARK: Reading the folder

    /// Reads the folder again and updates the list around the current picture.
    func index() {
        guard !isIndexing else {
            needsAnotherIndex = true
            return
        }
        isIndexing = true
        let (source, order, items, current, generation) = (playlist.source, sortOrder, playlist.items, playlist.current, indexGeneration)
        let dates = datesTaken
        Self.folderQueue.async { [weak self] in
            let result = Result<[ImageItem], Error> {
                var found: [ImageItem]
                switch source {
                case .folder(let folder):
                    found = try FolderScanner.scan(folder)
                    // A hidden file, or one with an unusual extension, is not in the scan but was opened by name.
                    if let current, !found.contains(where: { $0.url.path == current.url.path || $0.fileID == current.fileID }),
                        let own = try? FolderScanner.item(for: current.url)
                    {
                        found.append(own)
                    }
                case .selection: found = FolderScanner.refresh(items)
                }
                return SortEngine.sorted(found, by: order, datesTaken: order.key == .dateTaken ? dates.dates(for: found) : [:])
            }
            DispatchQueue.main.async { [weak self] in self?.finishIndex(result, generation: generation, order: order) }
        }
    }

    private func finishIndex(_ result: Result<[ImageItem], Error>, generation: Int, order: PictureOrder) {
        guard generation == indexGeneration else { return }
        isIndexing = false
        if needsAnotherIndex {
            needsAnotherIndex = false
            defer { index() }
            // The order changed while reading, so this result is already out of date.
            if order != sortOrder { return }
        }
        switch result {
        case .failure(let error):
            stepsWaiting = 0
            if case .folder(let folder) = playlist.source, error as? FileAccessError == .accessDenied { banner = .folderDenied(folder) }
            if playlist.current == nil { phase = .empty }
        case .success(let items):
            if case .folderDenied = banner { banner = nil }
            let change = playlist.update(with: items)
            let moved = stepsWaiting != 0 && playlist.move(by: stepsWaiting)
            stepsWaiting = 0
            if moved || change == .replaced || (playlist.current == nil && !isEmpty) {
                if change == .replaced { turns = 0 }
                showCurrent()
            } else if change == .refreshed {
                refreshCurrent()
            } else {
                prefetch()
            }
        }
    }

    private var isEmpty: Bool {
        if case .empty = phase { return true }
        return false
    }

    func sort(by order: PictureOrder) {
        guard order != sortOrder else { return }
        sortOrder = order
        if case .folder(let folder) = playlist.source { Preferences.sorting.setOrder(order, for: folder) }
        index()
    }

    func settingsChanged() {
        if playlist.wraps != Preferences.wraps { playlist.wraps = Preferences.wraps }
        canvas?.settingsChanged()
    }

    // MARK: Moving

    var canGoNext: Bool { playlist.canGoNext || (isIndexing && playlist.count == 1) }
    var canGoPrevious: Bool { playlist.canGoPrevious || (isIndexing && playlist.count == 1) }

    func move(_ step: Playlist.Step) {
        if isIndexing, playlist.count <= 1, case .folder = playlist.source {
            // The folder is still being read. Remember the keys and catch up when it arrives.
            if step == .next { stepsWaiting += 1 } else if step == .previous { stepsWaiting -= 1 }
            return
        }
        var moved = playlist
        guard moved.move(step) else { return }
        saveRotation()
        playlist = moved
        movingForward = step == .next || step == .first
        showCurrent()
    }

    /// Moves to a file by path, for example when the slide show ends on another picture.
    /// - Parameter page: Nil for any page if the file is on screen already, else the first.
    @discardableResult
    func select(path: String, page: Int? = nil) -> Bool {
        guard current?.url.path != path || self.page != page ?? self.page else { return true }
        var moved = playlist
        guard moved.select(path: path) else { return false }
        saveRotation()
        playlist = moved
        showCurrent(page: page ?? 0)
        return true
    }

    var canGoToNextPage: Bool { page < pageCount - 1 }
    var canGoToPreviousPage: Bool { page > 0 }

    /// Moves within a file that has several pages. Stops at both ends.
    func movePage(by offset: Int) {
        let target = page + offset
        guard target >= 0, target < pageCount else { return }
        saveRotation()
        showCurrent(page: target, isSameFile: true)
    }

    private func showCurrent(page: Int = 0, isSameFile: Bool = false) {
        request?.cancel()
        slowLoad?.cancel()
        playback.close()
        self.page = page
        showsPlayback = current?.isVideo ?? false
        // Coming back to a picture whose rotation is still being written: show it the way it will be.
        turns = current.flatMap { saving[$0.url.path]?.turns[page] } ?? 0
        if case .notice = banner { banner = nil }
        guard let item = current else {
            phase = .empty
            canvas?.clear()
            Pictures.loader.prefetch([], owner: id)
            return
        }
        if let image = Pictures.loader.cached(item) {
            show(.success(image), item: item)
        } else {
            phase = .loading
            // The page bar stays while another page loads.
            if !isSameFile, pageCount != 1 { pageCount = 1 }
            // The old picture stays for a moment, because most pictures arrive before a blank window would be noticed.
            let blank = DispatchWorkItem { [weak self] in self?.canvas?.clear() }
            slowLoad = blank
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: blank)
            request = Pictures.loader.load(item) { [weak self] event in
                MainActor.assumeIsolated { self?.handle(event, item: item) }
            }
        }
        prefetch()
        announce(isSameFile ? pageText : "\(item.name), \(positionText)")
    }

    private func handle(_ event: ImageLoader.Event, item: ImageItem) {
        guard item.version == current?.version else { return }
        slowLoad?.cancel()
        switch event {
        case .preview(let image): canvas?.display(image, item: item, turns: turns, isPreview: true)
        case .finished(let result):
            show(result, item: item)
            if pageCount > 1 { prefetch() }
        }
    }

    private func show(_ result: Result<DecodedImage, DecodeError>, item: ImageItem) {
        switch result {
        case .success(let image):
            if showsPlayback != (image.video != nil) { showsPlayback.toggle() }
            if pageCount != image.pageCount { pageCount = image.pageCount }
            // Another app took pages out of the file.
            if page != image.page { page = image.page }
            // The canvas goes first, so that the zoom it reports belongs to the new picture.
            canvas?.display(image, item: item, turns: turns)
            phase = .image(image)
            if let video = image.video {
                playback.open(item, video, plays: Preferences.playsVideos && !isBehindSlideshow) { [weak self] in self?.canvas?.show($0) }
            }
        case .failure(let error):
            canvas?.clear()
            showsPlayback = false
            pageCount = 1
            phase = .failed(error)
        }
    }

    private func prefetch() {
        // The next pages first, because they are part of what is being looked at.
        let pages = [page + 1, page - 1].filter { $0 >= 0 && $0 < pageCount }.compactMap { playlist.current?.at(page: $0) }
        Pictures.loader.prefetch(pages + playlist.neighbors(ahead: 3, behind: 1, movingForward: movingForward), owner: id)
    }

    /// The current file changed on disk. Swaps the new version in without resetting the zoom.
    private func refreshCurrent(savedTurns: Int = 0) {
        // Our own save is still running and will do this itself.
        guard let item = current, saving[item.url.path] == nil else { return }
        // The list knows files, not pages.
        if page != 0 { onCurrentChange?(item) }
        // A video that is renamed, or still being recorded, goes on playing. One that was replaced starts again.
        if playback.isShowing(item) {
            canvas?.rename(item)
            return prefetch()
        }
        request?.cancel()
        request = Pictures.loader.load(item) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, item.version == self.current?.version, case .finished(let result) = event else { return }
                self.turns -= savedTurns
                self.show(result, item: item)
            }
        }
        prefetch()
    }

    private func announce(_ text: String) {
        guard NSWorkspace.shared.isVoiceOverEnabled else { return }
        NSAccessibility.post(
            element: NSApp as Any, notification: .announcementRequested,
            userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    /// The window is closing or the app is quitting.
    func close() {
        saveRotation()
        request?.cancel()
        slowLoad?.cancel()
        playback.close()
        indexGeneration += 1
        watcher = nil
        Pictures.loader.prefetch([], owner: id)
        canvas?.clear()
    }

    // MARK: Zoom

    /// Called by the canvas after every change.
    func viewportChanged(_ viewport: Viewport) {
        if viewport != self.viewport { self.viewport = viewport }
    }

    // MARK: Rotating

    /// Whether a rotation of the current picture can be written to its file.
    var canSaveRotation: Bool { image.map { RotationWriter.canSave(typeIdentifier: $0.typeIdentifier) } ?? false }

    /// Turns the picture on screen. The file is changed later, when leaving the picture, so four turns write nothing.
    func rotate(by quarterTurns: Int) {
        guard image != nil, let item = current else { return }
        turns += quarterTurns
        canvas?.setTurns(turns)
        if Preferences.rotationPolicy == .save, !canSaveRotation {
            banner = .notice("This kind of file can’t store a rotation, so only the view was turned.")
        }
        let path = item.url.path
        undoManager.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated {
                guard model.select(path: path, page: item.page) else { return }
                model.rotateWhenLoaded(by: -quarterTurns)
            }
        }
        undoManager.setActionName(quarterTurns > 0 ? "Rotate Right" : "Rotate Left")
    }

    /// Undo may first have to go back to a picture that is no longer in memory.
    private func rotateWhenLoaded(by quarterTurns: Int, attempts: Int = 100) {
        if image != nil { return rotate(by: quarterTurns) }
        guard attempts > 0, case .loading = phase else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak self] in self?.rotateWhenLoaded(by: quarterTurns, attempts: attempts - 1) }
    }

    /// Writes the rotation on screen to the file, if the user chose that.
    func saveRotation(always: Bool = false) {
        guard always || Preferences.rotationPolicy == .save, canSaveRotation, let item = current else { return }
        let path = item.url.path
        let remaining = turns - (saving[path]?.turns[item.page] ?? 0)
        guard remaining % 4 != 0 else { return }
        saving[path, default: ([:], 0)].turns[item.page, default: 0] += remaining
        saving[path]!.writes += 1
        Self.fileQueue.async { [weak self] in
            let result = Result { try RotationWriter.rotate(item.url, page: item.page, quarterTurns: remaining) }
            let updated = try? FolderScanner.item(for: item.url)
            DispatchQueue.main.async { [weak self] in self?.finishSaving(result, item: item, updated: updated, turns: remaining) }
        }
    }

    private func finishSaving(_ result: Result<Void, Error>, item: ImageItem, updated: ImageItem?, turns: Int) {
        let path = item.url.path
        guard var state = saving[path] else { return }
        state.writes -= 1
        if case .failure = result {
            state.turns[item.page, default: 0] -= turns
            banner = .notice("The rotation of “\(item.name)” could not be saved. The file was not changed.")
        }
        saving[path] = state.writes > 0 ? state : nil
        guard state.writes == 0, state.turns.values.contains(where: { $0 != 0 }), let updated else { return }
        playlist.replace(updated)
        if current?.url.path == path { refreshCurrent(savedTurns: state.turns[page] ?? 0) }
    }

    var isSaving: Bool { !saving.isEmpty }

    /// Waits for file changes that are still being written.
    static func finishWriting() { fileQueue.sync {} }

    // MARK: Deleting

    /// Moves the current picture to the Trash and shows the next one.
    func moveToTrash(_ item: ImageItem) throws {
        var trashed: NSURL?
        try FileManager.default.trashItem(at: item.url, resultingItemURL: &trashed)
        if current?.url.path == item.url.path {
            turns = 0
            playlist.removeCurrent()
            showCurrent()
        }
        guard let trashed = trashed as URL? else { return }
        undoManager.registerUndo(withTarget: self) { model in MainActor.assumeIsolated { model.restore(item, from: trashed) } }
        undoManager.setActionName("Move to Trash")
    }

    /// Puts a file back, under another name if its own was taken in the meantime.
    private func restore(_ item: ImageItem, from trashed: URL) {
        let target = Self.freeName(for: item.url)
        do {
            // Fails rather than overwriting.
            try FileManager.default.moveItem(at: trashed, to: target)
        } catch {
            banner = .notice("“\(item.name)” could not be put back.")
            return
        }
        let restored = Self.item(target)
        saveRotation()
        let items = playlist.items + [restored]
        playlist.update(with: SortEngine.sorted(items, by: sortOrder, datesTaken: sortOrder.key == .dateTaken ? datesTaken.dates(for: items) : [:]))
        playlist.select(path: target.path)
        showCurrent()
        if target != item.url { banner = .notice("“\(item.name)” was put back as “\(restored.name)”, because another file has its name.") }
        undoManager.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated { if model.select(path: target.path) { try? model.moveToTrash(restored) } }
        }
        undoManager.setActionName("Move to Trash")
    }

    private static func freeName(for url: URL) -> URL {
        let base = url.deletingPathExtension().lastPathComponent
        let others = (2...).lazy.map { url.deletingLastPathComponent().appendingPathComponent("\(base) \($0)").appendingPathExtension(url.pathExtension) }
        return FileManager.default.fileExists(atPath: url.path) ? others.first { !FileManager.default.fileExists(atPath: $0.path) }! : url
    }

    // MARK: Text

    var positionText: String {
        guard let position = playlist.position else { return "" }
        if isIndexing, playlist.count == 1 { return "" }
        return "\(position) of \(playlist.count)"
    }

    var pageText: String { "Page \(page + 1) of \(pageCount)" }

    var dimensionsText: String {
        guard let image else { return "" }
        let size = turns % 2 == 0 ? image.pixelSize : CGSize(width: image.pixelSize.height, height: image.pixelSize.width)
        return "\(Int(size.width)) × \(Int(size.height))"
    }

    var zoomText: String { image == nil ? "" : "\(Int((viewport.zoom * 100).rounded()))%" }
}
