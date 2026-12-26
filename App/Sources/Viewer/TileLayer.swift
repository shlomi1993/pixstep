import QuartzCore
import ViewerCore

/// Shows the visible part of a very large picture in full resolution, one tile at a time.
///
/// Its coordinates are the file's stored pixels, with y pointing down.
@MainActor
final class TileLayer: CALayer {
    private let content = CALayer()
    private var decoder: RegionDecoder?
    private var version: ImageItem.Version?
    private var isOpening = false
    private var shown: [RegionDecoder.Tile: CALayer] = [:]
    private var loading: [RegionDecoder.Tile: Operation] = [:]
    private var wanted: [RegionDecoder.Tile] = []

    private static let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 3
        queue.qualityOfService = .userInitiated
        return queue
    }()

    nonisolated override init() {
        super.init()
        MainActor.assumeIsolated {
            isGeometryFlipped = true
            anchorPoint = .zero
            content.anchorPoint = .zero
            addSublayer(content)
        }
    }

    /// Core Animation copies layers this way while animating.
    nonisolated override init(layer: Any) { super.init(layer: layer) }
    @available(*, unavailable) nonisolated required init?(coder: NSCoder) { fatalError("not used") }

    var tileCount: Int { shown.count }
    var isWorking: Bool { !loading.isEmpty || isOpening }

    /// Stretches the upright picture over a rectangle of the parent layer.
    func fill(_ rect: CGRect) {
        guard let decoder else { return }
        let size = decoder.orientation.orientedSize(decoder.storedSize)
        bounds = CGRect(origin: .zero, size: size)
        position = rect.origin
        setAffineTransform(CGAffineTransform(scaleX: rect.width / size.width, y: rect.height / size.height))
        content.bounds = CGRect(origin: .zero, size: decoder.storedSize)
        content.setAffineTransform(decoder.orientation.transform(storedSize: decoder.storedSize))
    }

    /// Converts from another layer to stored pixels.
    override func convert(_ rect: CGRect, from layer: CALayer?) -> CGRect {
        decoder == nil ? super.convert(rect, from: layer) : content.convert(rect, from: layer)
    }

    /// Loads the tiles that cover an area and drops the rest.
    /// - Parameter scale: Screen pixels per stored pixel.
    func show(url: URL, version: ImageItem.Version, area: CGRect, scale: CGFloat) {
        guard self.version == version, let decoder else { return prepare(url: url, version: version) }
        wanted = decoder.tiles(covering: area, factor: RegionDecoder.factor(forScale: scale))
        let needed = Set(wanted)
        for (tile, operation) in loading where !needed.contains(tile) {
            operation.cancel()
            loading[tile] = nil
        }
        for tile in wanted where shown[tile] == nil && loading[tile] == nil { load(tile, with: decoder) }
        removeStale()
    }

    private func prepare(url: URL, version: ImageItem.Version) {
        guard self.version != version else { return }
        clear()
        self.version = version
        isOpening = true
        Self.queue.addOperation { [weak self] in
            let decoder = RegionDecoder(url: url)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.version == version else { return }
                self.isOpening = false
                self.decoder = decoder
                guard decoder != nil, let parent = self.superlayer else { return }
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                self.fill(parent.bounds)
                CATransaction.commit()
                self.onReady?()
            }
        }
    }

    /// Called when the file is open, so that the owner can ask for tiles.
    var onReady: (() -> Void)?

    private func load(_ tile: RegionDecoder.Tile, with decoder: RegionDecoder) {
        let version = version
        let operation = BlockOperation()
        operation.addExecutionBlock { [weak self, unowned operation] in
            guard !operation.isCancelled else { return }
            let bitmap = decoder.decode(tile)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.version == version, self.loading.removeValue(forKey: tile) != nil, let bitmap else { return }
                self.add(tile, bitmap, frame: decoder.frame(of: tile))
            }
        }
        loading[tile] = operation
        Self.queue.addOperation(operation)
    }

    private func add(_ tile: RegionDecoder.Tile, _ bitmap: Bitmap, frame: CGRect) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let layer = CALayer()
        layer.frame = frame
        layer.contents = bitmap.contents
        layer.contentsGravity = .resize
        // Without this, thin lines show between tiles at uneven zoom levels.
        layer.edgeAntialiasingMask = []
        content.addSublayer(layer)
        shown[tile] = layer
        removeStale()
        CATransaction.commit()
    }

    /// Coarser or finer tiles stay until everything wanted has arrived, so that sharpness never drops while zooming.
    private func removeStale() {
        let needed = Set(wanted)
        let isComplete = loading.isEmpty
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (tile, layer) in shown where !needed.contains(tile) && (isComplete || tile.factor == wanted.first?.factor) {
            layer.removeFromSuperlayer()
            shown[tile] = nil
        }
        CATransaction.commit()
    }

    func clear() {
        loading.values.forEach { $0.cancel() }
        loading = [:]
        shown.values.forEach { $0.removeFromSuperlayer() }
        shown = [:]
        wanted = []
        decoder = nil
        version = nil
        isOpening = false
    }
}
