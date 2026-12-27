import AVFoundation
import ImageIO
import UniformTypeIdentifiers

/// Which files count as pictures or videos.
public enum SupportedTypes {
    /// Drawn by the app with NSImage, because ImageIO cannot read it.
    public static let svg = "public.svg-image"
    static let tiff = "public.tiff"

    /// Readable by ImageIO, but not something people expect in a photo viewer: GPU texture containers.
    private static let excluded: Set<String> = [
        "com.apple.atx", "org.khronos.astc", "org.khronos.ktx", "org.khronos.ktx2", "public.pvr", "com.microsoft.dds",
    ]

    public static let identifiers: Set<String> = {
        let readable = CGImageSourceCopyTypeIdentifiers() as? [String] ?? []
        return Set(readable).subtracting(excluded).union([svg])
    }()

    /// What macOS can play. Other formats, such as MKV, are not listed in folders.
    public static let videoIdentifiers = Set(AVURLAsset.audiovisualTypes().map(\.rawValue).filter { UTType($0)?.conforms(to: .movie) ?? false })

    /// Videos that macOS can neither play nor name, unless another app has told it about them.
    private static let unplayable: Set<String> = ["asf", "f4v", "flv", "mkv", "mxf", "ogv", "rmvb", "webm", "wmv"]

    /// Files with these types often hold TypeScript instead, so `FolderScanner` looks inside.
    static let transportStreams: Set<String> = ["public.mpeg-2-transport-stream", "public.avchd-mpeg-2-transport-stream"]

    private static let cache = Locked<[String: String?]>([:])

    /// The type for a file extension, or nil if files with it are neither pictures nor videos.
    public static func identifier(forExtension fileExtension: String) -> String? {
        let key = fileExtension.lowercased()
        guard !key.isEmpty else { return nil }
        if let known = cache.withLock({ $0[key] }) { return known }
        let identifier = lookUp(key)
        cache.withLock { $0[key] = .some(identifier) }
        return identifier
    }

    private static func lookUp(_ fileExtension: String) -> String? {
        if fileExtension == "jfif" { return UTType.jpeg.identifier }
        guard let type = UTType(filenameExtension: fileExtension) else { return nil }
        if identifiers.contains(type.identifier) { return type.identifier }
        // A camera RAW type that ImageIO lists under a parent type.
        if type.conforms(to: .rawImage) || videoIdentifiers.contains(type.identifier) { return type.identifier }
        // Another app may have claimed the extension for a type of its own.
        return UTType.types(tag: fileExtension, tagClass: .filenameExtension, conformingTo: .movie).first { videoIdentifiers.contains($0.identifier) }?
            .identifier
    }

    /// The type of a video that is not listed, but can be opened by name. The message about it can then be clear.
    static func unplayableVideo(forExtension fileExtension: String) -> String? {
        // The result is a made-up type if macOS does not know the extension, so never ask about other ones.
        guard unplayable.contains(fileExtension.lowercased()) else { return nil }
        return UTType(filenameExtension: fileExtension, conformingTo: .movie)?.identifier
    }

    /// The "Kind" shown to the user, such as "JPEG image".
    public static func kindDescription(for identifier: String) -> String {
        guard let type = UTType(identifier) else { return identifier }
        return type.localizedDescription ?? (type.conforms(to: .movie) ? UTType.movie.localizedDescription : nil) ?? identifier
    }

    /// Also true for videos that macOS cannot play.
    public static func isVideo(_ identifier: String) -> Bool {
        // Asking the system is slow, and rarely needed.
        if videoIdentifiers.contains(identifier) { return true }
        return !identifiers.contains(identifier) && UTType(identifier)?.conforms(to: .movie) ?? false
    }

    public static func isRAW(_ identifier: String) -> Bool {
        UTType(identifier)?.conforms(to: .rawImage) ?? false
    }
}
