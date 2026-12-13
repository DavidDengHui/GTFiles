import Foundation

struct FileEntry: Identifiable, Hashable, Sendable {
    static let resourceKeys: Set<URLResourceKey> = [
        .isDirectoryKey,
        .isSymbolicLinkKey,
        .fileSizeKey,
        .contentModificationDateKey,
        .creationDateKey,
        .isHiddenKey,
    ]

    let url: URL
    let name: String
    let isDirectory: Bool
    let isSymbolicLink: Bool
    let size: Int64?
    let createdAt: Date?
    let modifiedAt: Date?

    var id: String { url.path }
    var pathExtension: String { url.pathExtension.lowercased() }

    init(url: URL) throws {
        let values = try url.resourceValues(forKeys: FileEntry.resourceKeys)
        self.url = url
        self.name = url.lastPathComponent
        self.isDirectory = values.isDirectory ?? false
        self.isSymbolicLink = values.isSymbolicLink ?? false
        self.size = values.fileSize.map(Int64.init)
        self.createdAt = values.creationDate
        self.modifiedAt = values.contentModificationDate
    }
}
