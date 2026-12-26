import Darwin
import Foundation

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

/// Lists the pictures in a folder.
public enum FolderScanner {
    /// The pictures directly inside a folder, in no particular order. Skips hidden files, subfolders and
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
            // Cheap checks first: most entries that are not pictures are rejected without touching the disk.
            if entry.pointee.d_type == DT_DIR { continue }
            let length = Int(entry.pointee.d_namlen)
            let name = withUnsafeBytes(of: &entry.pointee.d_name) { String(decoding: $0.prefix(length), as: UTF8.self) }
            guard !name.hasPrefix("."), let type = SupportedTypes.identifier(forExtension: (name as NSString).pathExtension) else { continue }
            let url = folder.appendingPathComponent(name, isDirectory: false)
            guard let item = try? makeItem(url, type: type, allowHidden: false) else { continue }
            items.append(item)
        }
        return items
    }

    /// The item for one file the user asked for by name. Unlike `scan`, accepts hidden files and any extension,
    /// because an explicit request should be tried rather than ignored.
    public static func item(for url: URL) throws -> ImageItem {
        let type = SupportedTypes.identifier(forExtension: url.pathExtension) ?? "public.data"
        guard let item = try makeItem(url, type: type, allowHidden: true) else { throw FileAccessError.notFound }
        return item
    }

    public static func isFolder(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    private static func makeItem(_ url: URL, type: String, allowHidden: Bool) throws -> ImageItem? {
        var link = stat()
        guard lstat(url.path, &link) == 0 else { throw FileAccessError(errno: errno) }
        if !allowHidden, link.st_flags & UInt32(UF_HIDDEN) != 0 { return nil }
        var info = link
        if link.st_mode & S_IFMT == S_IFLNK, stat(url.path, &info) != 0 { throw FileAccessError(errno: errno) }
        guard info.st_mode & S_IFMT == S_IFREG else { return nil }
        return ImageItem(
            url: url, fileID: FileID(device: info.st_dev, inode: info.st_ino), size: info.st_size,
            modified: Date(info.st_mtimespec), created: Date(info.st_birthtimespec), typeIdentifier: type,
            isDataless: info.st_flags & UInt32(SF_DATALESS) != 0)
    }
}

extension Date {
    fileprivate init(_ time: timespec) {
        self.init(timeIntervalSince1970: Double(time.tv_sec) + Double(time.tv_nsec) / 1_000_000_000)
    }
}
