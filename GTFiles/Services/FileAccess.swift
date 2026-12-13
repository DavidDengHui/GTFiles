import Foundation
import UniformTypeIdentifiers

final class FileAccess: @unchecked Sendable {
    let baseURL: URL

    private let lock = NSLock()
    private var openCount = 0
    private var didStartScope = false

    init(baseURL: URL, bookmark: Bool) {
        self.baseURL = baseURL
    }

    func open() {
        lock.lock()
        defer { lock.unlock() }
        if openCount == 0 {
            didStartScope = baseURL.startAccessingSecurityScopedResource()
        }
        openCount += 1
    }

    func close() {
        lock.lock()
        defer { lock.unlock() }
        guard openCount > 0 else { return }
        openCount -= 1
        if openCount == 0 {
            if didStartScope {
                baseURL.stopAccessingSecurityScopedResource()
            }
            didStartScope = false
        }
    }

    @discardableResult
    func withOpen<T>(_ body: () throws -> T) rethrows -> T {
        open()
        defer { close() }
        return try body()
    }

    var documentsURL: URL {
        withOpen {
            let documents = baseURL.appendingPathComponent("Documents", isDirectory: true)
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: documents.path, isDirectory: &isDirectory), isDirectory.boolValue {
                return documents
            }
            return baseURL
        }
    }

    var resourceURL: URL {
        documentsURL.appendingPathComponent("Resource", isDirectory: true)
    }
}

enum GuangtieAccess {
    static let containerIdentifier = "com.weaver.emobile10"
    static let bookmarkKey = "com.ddh.GTFiles.bookmark"

    static func findDirectContainer() -> URL? {
        let parent = URL(fileURLWithPath: "/private/var/mobile/Containers/Data/Application", isDirectory: true)
        guard let candidates = try? FileManager.default.contentsOfDirectory(at: parent, includingPropertiesForKeys: [.isDirectoryKey], options: []) else {
            return nil
        }
        for candidate in candidates {
            let metadata = candidate.appendingPathComponent(".com.apple.mobile_container_manager.metadata.plist")
            guard let data = try? Data(contentsOf: metadata),
                  let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
                  let identifier = plist["MCMMetadataIdentifier"] as? String,
                  identifier == containerIdentifier else {
                continue
            }
            let documents = candidate.appendingPathComponent("Documents", isDirectory: true)
            if (try? FileManager.default.contentsOfDirectory(atPath: documents.path)) != nil {
                return candidate
            }
        }
        return nil
    }

    static func loadBookmark() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        var isStale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &isStale) else {
            return nil
        }
        if isStale {
            if let refreshed = try? url.bookmarkData() {
                UserDefaults.standard.set(refreshed, forKey: bookmarkKey)
            }
        }
        return url
    }

    static func storeBookmark(for url: URL) -> Bool {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }
        guard let data = try? url.bookmarkData() else { return false }
        UserDefaults.standard.set(data, forKey: bookmarkKey)
        return true
    }

    static func clearBookmark() {
        UserDefaults.standard.removeObject(forKey: bookmarkKey)
    }

    static func isIPNamedFolder(_ name: String) -> Bool {
        name.range(of: #"^\d{1,3}(\.\d{1,3}){3}_"#, options: .regularExpression) != nil
    }

    static func isNumericChatFolder(_ name: String) -> Bool {
        name.range(of: #"^\d{6,}$"#, options: .regularExpression) != nil
    }
}
