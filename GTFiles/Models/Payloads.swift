import Foundation

struct FavoriteItem: Codable, Identifiable, Hashable, Sendable {
    var relativePath: String
    var name: String
    var isDirectory: Bool
    var addedAt: Date

    var id: String { relativePath }
}

struct AlertPayload: Identifiable {
    let id = UUID()
    var title: String
    var message: String
    var actionTitle: String?
    var action: (() -> Void)?
}

struct SharePayload: Identifiable {
    let id = UUID()
    let urls: [URL]
}

struct InfoPayload: Identifiable {
    let id = UUID()
    let info: FileInfo
}

struct ChatSelectionPayload: Identifiable {
    let id = UUID()
    let folder: FileEntry
    let files: [FileEntry]
}

struct PreviewImagePayload: Identifiable {
    let id = UUID()
    let url: URL
    let entry: FileEntry
}

struct SearchHit: Identifiable, Sendable {
    let entry: FileEntry
    let relativePath: String
    var id: String { entry.id }
}

struct DirectoryStats: Sendable {
    var bytes: Int64 = 0
    var itemCount: Int = 0
    var truncated: Bool = false
}

struct StorageCategory: Identifiable, Sendable {
    let id: String
    let name: String
    let symbol: String
    let url: URL?
    var bytes: Int64
    var itemCount: Int
}

struct AccountFolder: Identifiable, Sendable {
    let id: String
    let hash: String
    let url: URL
    let bytes: Int64
    let itemCount: Int
}

struct FileInfo: Sendable {
    var name: String
    var path: String
    var kind: String
    var sizeText: String
    var createdText: String
    var modifiedText: String
    var owner: String
    var permissions: String
    var inode: String
    var itemCount: String?
}
