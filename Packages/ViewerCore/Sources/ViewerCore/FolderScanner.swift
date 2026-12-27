import Darwin
import Foundation
import UniformTypeIdentifiers

public enum FileAccessError: Error, Equatable {
    /// macOS or the file system refused.
    case accessDenied
    case notFound
    case other(code: Int32)

    init(errno code: Int32) {
        switch code {
        case EPERM, EACCES: self = .accessDenied
        case ENOENT, ENOTDIR: self = .notFound
        default: self = .other(code: code)
        }
    }
}

/// Lists the pictures and videos in a folder.
public enum FolderScanner {
    /// The pictures and videos directly inside a folder, in no particular order. Skips hidden files, subfolders and
    /// packages. Follows links to files, and skips links that lead nowhere.
    public static func scan(_ folder: URL) throws -> [ImageItem] {
        guard let stream = opendir(folder.path) else { throw FileAccessError(errno: errno) }
        defer { closedir(stream) }
        var items: [ImageItem] = []
        while true {
            errno = 0
            guard let entry = readdir(stream) else {
                if errno != 0 { throw FileAccessError(errno: errno) }
                break
            }
            // Cheap checks first: most other entries are rejected without touching the disk.
            if entry.pointee.d_type == DT_DIR { continue }
            let length = Int(entry.pointee.d_namlen)
            let name = withUnsafeBytes(of: &entry.pointee.d_name) { String(decoding: $0.prefix(length), as: UTF8.self) }
            guard !name.hasPrefix("."), let type = SupportedTypes.identifier(forExtension: (name as NSString).pathExtension) else { continue }
            let url = folder.appendingPathComponent(name, isDirectory: false)
            guard let item = try? makeItem(url, type: type, isExplicit: false) else { continue }
            items.append(item)
        }
        return items
    }

    /// The item for one file the user asked for by name. Unlike `scan`, accepts hidden files and any extension,
    /// because an explicit request should be tried rather than ignored.
    public static func item(for url: URL) throws -> ImageItem {
        // A video that macOS cannot play keeps its type, so that the message about it can be clear.
        let unplayable = UTType(filenameExtension: url.pathExtension, conformingTo: .movie).flatMap { $0.isDeclared ? $0.identifier : nil }
        let type = SupportedTypes.identifier(forExtension: url.pathExtension) ?? unplayable ?? "public.data"
        guard let item = try makeItem(url, type: type, isExplicit: true) else { throw FileAccessError.notFound }
        return item
    }

    /// Looks the same files up again: drops the ones that are gone and follows the ones that were renamed in their folder.
    /// Used for selections, which never gain files.
    public static func refresh(_ items: [ImageItem]) -> [ImageItem] {
        var folders: [URL: [FileID: ImageItem]] = [:]
        return items.compactMap { item in
            if let same = try? self.item(for: item.url) { return same }
            guard let id = item.fileID else { return nil }
            let folder = item.url.deletingLastPathComponent()
            let byID =
                folders[folder]
                ?? Dictionary((try? scan(folder))?.compactMap { found in found.fileID.map { ($0, found) } } ?? [], uniquingKeysWith: { a, _ in a })
            folders[folder] = byID
            return byID[id]
        }
    }

    public static func isFolder(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    private static func makeItem(_ url: URL, type: String, isExplicit: Bool) throws -> ImageItem? {
        var link = stat()
        guard lstat(url.path, &link) == 0 else { throw FileAccessError(errno: errno) }
        if !isExplicit, link.st_flags & UInt32(UF_HIDDEN) != 0 { return nil }
        var info = link
        if link.st_mode & S_IFMT == S_IFLNK, stat(url.path, &info) != 0 { throw FileAccessError(errno: errno) }
        guard info.st_mode & S_IFMT == S_IFREG else { return nil }
        let isDataless = info.st_flags & UInt32(SF_DATALESS) != 0
        var type = type
        if SupportedTypes.transportStreams.contains(type), !(isDataless ? isExplicit : isTransportStream(url)) {
            guard isExplicit else { return nil }
            type = "public.data"
        }
        return ImageItem(
            url: url, fileID: FileID(device: info.st_dev, inode: info.st_ino), size: info.st_size,
            modified: Date(info.st_mtimespec), created: Date(info.st_birthtimespec), typeIdentifier: type,
            isDataless: isDataless)
    }

    /// Tells videos from TypeScript files, which use the same extensions. A stream is made of packets of 188 bytes that
    /// each begin with a G, in cameras with a 4-byte time before it.
    private static func isTransportStream(_ url: URL) -> Bool {
        guard let file = try? FileHandle(forReadingFrom: url), let start = try? file.read(upToCount: 197), start.count == 197 else { return false }
        return start[0] == 0x47 && start[188] == 0x47 || start[4] == 0x47 && start[196] == 0x47
    }
}

extension Date {
    fileprivate init(_ time: timespec) {
        self.init(timeIntervalSince1970: Double(time.tv_sec) + Double(time.tv_nsec) / 1_000_000_000)
    }
}
