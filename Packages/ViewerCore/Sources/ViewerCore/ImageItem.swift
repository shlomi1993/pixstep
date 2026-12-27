import Foundation

/// Identifies a file on disk regardless of its name, so a renamed file can be recognized.
public struct FileID: Hashable, Sendable {
    public let device: Int32
    public let inode: UInt64

    public init(device: Int32, inode: UInt64) {
        self.device = device
        self.inode = inode
    }
}

/// One picture or video in a list, with the attributes needed to sort it and to notice that it changed.
public struct ImageItem: Hashable, Sendable, Identifiable {
    /// Changes whenever the file's contents may have changed. Used as the cache key.
    public struct Version: Hashable, Sendable {
        public let path: String
        public let fileID: FileID?
        public let size: Int64
        public let modified: Date
        public let page: Int
    }

    public let url: URL
    public let name: String
    public let fileID: FileID?
    public let size: Int64
    public let modified: Date
    public let created: Date
    public let typeIdentifier: String
    /// An iCloud file whose contents are not on this Mac.
    public let isDataless: Bool
    /// Counted from 0, in a file with several pages.
    public private(set) var page = 0

    public var id: String { url.path }
    public var isVideo: Bool { SupportedTypes.isVideo(typeIdentifier) }
    public var version: Version { Version(path: url.path, fileID: fileID, size: size, modified: modified, page: page) }

    /// Another page of the same file.
    public func at(page: Int) -> ImageItem {
        var item = self
        item.page = page
        return item
    }

    public init(
        url: URL, fileID: FileID? = nil, size: Int64 = 0, modified: Date = .distantPast, created: Date = .distantPast,
        typeIdentifier: String = "public.image", isDataless: Bool = false
    ) {
        self.url = url
        self.name = url.lastPathComponent
        self.fileID = fileID
        self.size = size
        self.modified = modified
        self.created = created
        self.typeIdentifier = typeIdentifier
        self.isDataless = isDataless
    }
}
