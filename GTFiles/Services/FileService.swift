import Foundation
import UniformTypeIdentifiers

struct FileService: Sendable {
    let access: FileAccess

    private var fileManager: FileManager { FileManager.default }

    func list(_ directory: URL) throws -> [FileEntry] {
        access.open()
        defer { access.close() }
        let urls = try fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: Array(FileEntry.resourceKeys),
            options: []
        )
        return urls.compactMap { try? FileEntry(url: $0) }
    }

    func latestChatFolder(resourceURL: URL) throws -> (folder: FileEntry, files: [FileEntry])? {
        guard fileManager.fileExists(atPath: resourceURL.path) else { throw GTError.resourceMissing }
        let items = try list(resourceURL)
        let numeric = items.filter { $0.isDirectory && GuangtieAccess.isNumericChatFolder($0.name) }
        let candidates: [FileEntry]
        if numeric.isEmpty {
            candidates = items.filter {
                $0.isDirectory
                    && !GuangtieAccess.isIPNamedFolder($0.name)
                    && !$0.name.hasPrefix(".")
                    && $0.name != "backgroudTask"
            }
        } else {
            candidates = numeric
        }
        guard let folder = candidates.max(by: { lhs, rhs in
            let left = lhs.modifiedAt ?? .distantPast
            let right = rhs.modifiedAt ?? .distantPast
            if left == right { return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending }
            return left < right
        }) else {
            return nil
        }
        let files = try list(folder.url).filter { !$0.isDirectory }
        return (folder, files)
    }

    func latestProcessFile(resourceURL: URL) throws -> FileEntry? {
        guard fileManager.fileExists(atPath: resourceURL.path) else { throw GTError.resourceMissing }
        let items = try list(resourceURL)
        let files = items.filter { !$0.isDirectory && $0.name != ".DS_Store" }
        return files.max(by: { lhs, rhs in
            let left = lhs.modifiedAt ?? .distantPast
            let right = rhs.modifiedAt ?? .distantPast
            if left == right { return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending }
            return left < right
        })
    }

    static let imageExtensions: Set<String> = [
        "jpg", "jpeg", "png", "gif", "heic", "heif", "webp", "bmp", "tif", "tiff",
    ]

    /// Every image under the given root (usually the app Documents folder),
    /// newest first. Work is capped at `scanCap` candidates; at most `limit`
    /// images are returned, `truncated` reports that either cap was hit.
    func images(in root: URL, limit: Int = 3000, scanCap: Int = 20000) throws -> (items: [FileEntry], truncated: Bool) {
        access.open()
        defer { access.close() }
        guard fileManager.fileExists(atPath: root.path) else { throw GTError.resourceMissing }
        guard let enumerator = fileManager.enumerator(
            at: root,
            includingPropertiesForKeys: Array(FileEntry.resourceKeys),
            options: [.skipsPackageDescendants, .skipsHiddenFiles],
            errorHandler: { _, _ in true }
        ) else { return ([], false) }

        var images: [FileEntry] = []
        var truncated = false
        while let item = enumerator.nextObject() as? URL {
            guard Self.imageExtensions.contains(item.pathExtension.lowercased()) else { continue }
            guard let entry = try? FileEntry(url: item), !entry.isDirectory else { continue }
            images.append(entry)
            if images.count >= scanCap {
                truncated = true
                break
            }
        }
        images.sort { lhs, rhs in
            let left = lhs.modifiedAt ?? .distantPast
            let right = rhs.modifiedAt ?? .distantPast
            if left == right { return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending }
            return left > right
        }
        if images.count > limit {
            images = Array(images.prefix(limit))
            truncated = true
        }
        return (images, truncated)
    }

    func latestImage(in root: URL) throws -> FileEntry? {
        try images(in: root, limit: 1).items.first
    }

    func search(_ keyword: String, in root: URL, limit: Int = 500) -> [SearchHit] {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        access.open()
        defer { access.close() }
        let documents = access.documentsURL
        guard let enumerator = fileManager.enumerator(
            at: root,
            includingPropertiesForKeys: Array(FileEntry.resourceKeys),
            options: [.skipsPackageDescendants],
            errorHandler: { _, _ in true }
        ) else { return [] }

        var hits: [SearchHit] = []
        while let item = enumerator.nextObject() as? URL {
            if hits.count >= limit { break }
            guard item.lastPathComponent.localizedCaseInsensitiveContains(trimmed) else { continue }
            guard let entry = try? FileEntry(url: item) else { continue }
            hits.append(SearchHit(entry: entry, relativePath: Format.relativePath(item, from: documents)))
        }
        return hits.sorted { lhs, rhs in
            if lhs.entry.isDirectory != rhs.entry.isDirectory { return lhs.entry.isDirectory }
            return lhs.relativePath.localizedStandardCompare(rhs.relativePath) == .orderedAscending
        }
    }

    func stageForSharing(_ urls: [URL]) throws -> (items: [URL], stagingDir: URL) {
        access.open()
        defer { access.close() }
        let stagingDir = try makeStagingDirectory(prefix: "Share")
        var staged: [URL] = []
        for url in urls {
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
                throw GTError.fileMissing(url.lastPathComponent)
            }
            if isDirectory.boolValue {
                let name = uniqueName(url.lastPathComponent + ".zip", in: stagingDir)
                let destination = stagingDir.appendingPathComponent(name)
                try ZipWriter.zip(directory: url, to: destination)
                staged.append(destination)
            } else {
                let destination = uniqueName(url.lastPathComponent, in: stagingDir)
                let target = stagingDir.appendingPathComponent(destination)
                try fileManager.copyItem(at: url, to: target)
                staged.append(target)
            }
        }
        return (staged, stagingDir)
    }

    func stageForPreview(_ url: URL) throws -> URL {
        access.open()
        defer { access.close() }
        let stagingDir = try makeStagingDirectory(prefix: "Preview")
        let destination = stagingDir.appendingPathComponent(uniqueName(url.lastPathComponent, in: stagingDir))
        try fileManager.copyItem(at: url, to: destination)
        return destination
    }

    func directoryStats(_ directory: URL, maxItems: Int = 20000) -> DirectoryStats {
        access.open()
        defer { access.close() }
        var stats = DirectoryStats()
        stats.itemCount = (try? fileManager.contentsOfDirectory(atPath: directory.path).count) ?? 0
        guard let enumerator = fileManager.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
            options: [],
            errorHandler: { _, _ in true }
        ) else { return stats }

        var total = 0
        while let item = enumerator.nextObject() as? URL {
            total += 1
            if total >= maxItems {
                stats.truncated = true
                break
            }
            let values = try? item.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
            if values?.isDirectory != true {
                stats.bytes += Int64(values?.fileSize ?? 0)
            }
        }
        return stats
    }

    func info(for url: URL) -> FileInfo {
        access.open()
        defer { access.close() }
        let attributes = try? fileManager.attributesOfItem(atPath: url.path)
        let values = try? url.resourceValues(forKeys: FileEntry.resourceKeys)
        let isDirectory = values?.isDirectory ?? false

        let size: Int64
        var itemCount: String?
        if isDirectory {
            let stats = directoryStats(url, maxItems: 5000)
            size = stats.bytes
            itemCount = stats.truncated ? "\(stats.itemCount)+" : "\(stats.itemCount)"
        } else {
            size = Int64(values?.fileSize ?? 0)
        }

        let permissionsValue = (attributes?[.posixPermissions] as? NSNumber)?.intValue
        let permissions: String
        if let permissionsValue {
            permissions = (isDirectory ? "d" : "-") + permissionString(permissionsValue) + " (" + String(permissionsValue, radix: 8) + ")"
        } else {
            permissions = "—"
        }

        let ownerID = (attributes?[.ownerAccountID] as? NSNumber)?.intValue
        let groupID = (attributes?[.groupOwnerAccountID] as? NSNumber)?.intValue
        let ownerName = attributes?[.ownerAccountName] as? String
        var owner = "—"
        if let ownerID, let groupID {
            owner = "uid \(ownerID), gid \(groupID)"
        } else if let ownerName {
            owner = ownerName
        }

        let inode = (attributes?[.systemFileNumber] as? NSNumber)?.intValue
        let device = (attributes?[.systemNumber] as? NSNumber)?.intValue
        let inodeText: String
        if let inode {
            inodeText = device != nil ? "\(inode)（device \(device!)）" : "\(inode)"
        } else {
            inodeText = "—"
        }

        return FileInfo(
            name: url.lastPathComponent,
            path: url.path,
            kind: kindDescription(url: url, isDirectory: isDirectory),
            sizeText: Format.bytes(size),
            createdText: Format.detailDate(values?.creationDate),
            modifiedText: Format.detailDate(values?.contentModificationDate),
            owner: owner,
            permissions: permissions,
            inode: inodeText,
            itemCount: itemCount
        )
    }

    func delete(_ url: URL) throws {
        access.open()
        defer { access.close() }
        try fileManager.removeItem(at: url)
    }

    func createFolder(in directory: URL, preferredName: String = "新建文件夹") throws -> URL {
        access.open()
        defer { access.close() }
        var name = preferredName
        var index = 2
        while fileManager.fileExists(atPath: directory.appendingPathComponent(name).path) {
            name = "\(preferredName) \(index)"
            index += 1
        }
        let url = directory.appendingPathComponent(name)
        try fileManager.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    func rename(_ url: URL, to name: String) throws -> URL {
        access.open()
        defer { access.close() }
        let destination = url.deletingLastPathComponent().appendingPathComponent(name)
        guard !fileManager.fileExists(atPath: destination.path) else {
            throw GTError.renameConflict(name)
        }
        try fileManager.moveItem(at: url, to: destination)
        return destination
    }

    private func kindDescription(url: URL, isDirectory: Bool) -> String {
        if isDirectory { return "文件夹" }
        let ext = url.pathExtension.lowercased()
        guard !ext.isEmpty, let type = UTType(filenameExtension: ext), let description = type.localizedDescription else {
            return ext.isEmpty ? "文件" : "\(ext.uppercased()) 文件"
        }
        return description
    }

    private func permissionString(_ value: Int) -> String {
        let masks: [(Int, Character)] = [(0o400, "r"), (0o200, "w"), (0o100, "x"), (0o040, "r"), (0o020, "w"), (0o010, "x"), (0o004, "r"), (0o002, "w"), (0o001, "x")]
        return String(masks.map { value & $0.0 != 0 ? $0.1 : "-" })
    }

    private func makeStagingDirectory(prefix: String) throws -> URL {
        let caches = fileManager.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let root = caches.appendingPathComponent("GTShare", isDirectory: true)
        let directory = root.appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func uniqueName(_ name: String, in directory: URL) -> String {
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = name
        var index = 2
        while fileManager.fileExists(atPath: directory.appendingPathComponent(candidate).path) {
            candidate = ext.isEmpty ? "\(base) \(index)" : "\(base) \(index).\(ext)"
            index += 1
        }
        return candidate
    }
}
