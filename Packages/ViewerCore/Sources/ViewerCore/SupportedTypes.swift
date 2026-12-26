import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Which files count as pictures.
public enum SupportedTypes {
    /// Drawn by the app with NSImage, because ImageIO cannot read it.
    public static let svg = "public.svg-image"

    /// Readable by ImageIO, but not something people expect in a photo viewer: GPU texture containers.
    private static let excluded: Set<String> = [
        "com.apple.atx", "org.khronos.astc", "org.khronos.ktx", "org.khronos.ktx2", "public.pvr", "com.microsoft.dds",
    ]

    public static let identifiers: Set<String> = {
        let readable = CGImageSourceCopyTypeIdentifiers() as? [String] ?? []
        return Set(readable).subtracting(excluded).union([svg])
    }()

    private static let cache = Locked<[String: String?]>([:])

    /// The picture type for a file extension, or nil if files with it are not pictures.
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
        return type.conforms(to: .rawImage) ? type.identifier : nil
    }

    /// The "Kind" shown to the user, such as "JPEG image".
    public static func kindDescription(for identifier: String) -> String {
        UTType(identifier)?.localizedDescription ?? identifier
    }

    public static func isRAW(_ identifier: String) -> Bool {
        UTType(identifier)?.conforms(to: .rawImage) ?? false
    }
}
