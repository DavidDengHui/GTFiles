import Foundation
import Combine
import ImageIO
import UIKit

@MainActor
final class AppModel: ObservableObject {
    enum AccessMode: Equatable {
        case direct
        case escaped
        case searching
        case unavailable
    }

    @Published private(set) var mode: AccessMode = .searching
    @Published private(set) var isResolved = false
    @Published private(set) var accessLabel = "正在检测…"
    @Published private(set) var accessDetail = ""
    @Published private(set) var baseURL: URL?
    @Published private(set) var documentsURL: URL?
    @Published private(set) var resourceURL: URL?
    @Published private(set) var dataVersion = 0

    @Published var isBusy = false
    @Published var busyText = ""
    @Published var alert: AlertPayload?
    @Published var share: SharePayload?
    @Published var chatSelection: ChatSelectionPayload?
    @Published var previewURL: URL?
    @Published var info: InfoPayload?

    let favorites: FavoritesStore

    private(set) var access: FileAccess?
    private var cancellables: Set<AnyCancellable> = []
    private var shareStagingRoot: URL?
    private var previewStagingRoot: URL?

    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"

    init() {
        favorites = FavoritesStore()
        favorites.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        Self.clearAllStaging()
        Task { await bootstrap() }
    }

    var rootURL: URL? { baseURL }
    var isAuthorized: Bool {
        switch mode {
        case .direct, .escaped: return true
        case .searching, .unavailable: return false
        }
    }

    // MARK: - Bootstrap

    func bootstrap() async {
        #if DEBUG
        if let demo = Self.demoRoot() {
            activate(FileAccess(containerURL: demo, mode: .direct), mode: .direct)
            isResolved = true
            return
        }
        #endif

        let escape = SandboxEscape.shared()

        // 1. Try direct access first (TrollStore / jailbreak)
        let direct = await Task.detached(priority: .userInitiated) {
            GuangtieAccess.findDirectContainer()
        }.value
        if let direct {
            activate(FileAccess(containerURL: direct, mode: .direct), mode: .direct)
            isResolved = true
            return
        }

        // 2. Try sandbox escape (worse_query)
        if escape.available {
            accessLabel = "正在获取访问权限…"
            accessDetail = escape.statusDescription

            let poller = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    if let text = escape.progressText, !text.isEmpty {
                        self?.accessDetail = text
                    }
                    try? await Task.sleep(nanoseconds: 400_000_000)
                }
            }
            let containerPath = await Task.detached(priority: .userInitiated) {
                escape.findContainer(forBundleID: GuangtieAccess.containerIdentifier)
            }.value
            poller.cancel()
            accessDetail = escape.statusDescription

            if let containerPath {
                let fa = FileAccess(containerURL: URL(fileURLWithPath: containerPath), mode: .escaped)
                if fa.isContainerAccessible {
                    activate(fa, mode: .escaped)
                    isResolved = true
                    return
                }
            }
        }

        // 3. Unavailable
        accessLabel = "无法访问"
        accessDetail = escape.statusDescription
        mode = .unavailable
        isResolved = true
    }

    func retryBootstrap() {
        guard !isBusy else { return }
        mode = .searching
        accessLabel = "正在检测…"
        accessDetail = ""
        baseURL = nil
        documentsURL = nil
        resourceURL = nil
        access = nil
        isResolved = false
        dataVersion += 1
        Task { await bootstrap() }
    }

    // MARK: - Activation

    private func activate(_ fa: FileAccess, mode: AccessMode) {
        access = fa
        self.mode = mode
        baseURL = fa.containerURL
        documentsURL = fa.documentsURL
        resourceURL = fa.resourceURL
        switch mode {
        case .direct:
            accessLabel = "直达访问 · 完整应用目录"
        case .escaped:
            accessLabel = "沙箱访问 · \(SandboxEscape.shared().route)"
        case .searching:
            break
        case .unavailable:
            break
        }
        accessDetail = fa.containerURL.path
        isResolved = true
    }

    // MARK: - Reading

    func listEntries(at url: URL) async -> [FileEntry]? {
        guard let access else { return nil }
        let service = FileService(access: access)
        do {
            return try await Task.detached(priority: .userInitiated) {
                try service.list(url)
            }.value
        } catch {
            presentError(error)
            return nil
        }
    }

    func search(_ keyword: String) async -> [SearchHit] {
        guard let access, let resourceURL else { return [] }
        let service = FileService(access: access)
        return await Task.detached(priority: .userInitiated) {
            service.search(keyword, in: resourceURL)
        }.value
    }

    /// All flow and mail attachments directly under the resource root, newest first.
    func allAttachments() async -> [FileEntry] {
        guard let resourceURL else { return [] }
        let items = await listEntries(at: resourceURL) ?? []
        return items
            .filter { !$0.isDirectory && !$0.name.hasPrefix(".") }
            .sorted { lhs, rhs in
                let left = lhs.modifiedAt ?? .distantPast
                let right = rhs.modifiedAt ?? .distantPast
                if left == right { return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending }
                return left > right
            }
    }

    // MARK: - Images

    private static let thumbnailCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 400
        return cache
    }()

    /// Images anywhere in the app Documents tree (chat folders included), newest first.
    func allImages() async -> (items: [FileEntry], truncated: Bool) {
        guard let access, let documentsURL else { return ([], false) }
        let service = FileService(access: access)
        do {
            return try await Task.detached(priority: .userInitiated) {
                try service.images(in: documentsURL)
            }.value
        } catch {
            presentError(error)
            return ([], false)
        }
    }

    func previewLatestImage() {
        guard isResolved else {
            waitForResolution { [weak self] in self?.previewLatestImage() }
            return
        }
        guard let access, let documentsURL else { showUnavailable(); return }
        let service = FileService(access: access)
        Task {
            do {
                guard let image = try await perform("正在定位最新图片…", {
                    try service.latestImage(in: documentsURL)
                }) else {
                    throw GTError.noImage
                }
                preview(image)
            } catch {
                presentError(error)
            }
        }
    }

    func imageThumbnail(for entry: FileEntry, maxPixel: CGFloat = 320) async -> UIImage? {
        let key = "\(entry.id)|\(entry.modifiedAt?.timeIntervalSince1970 ?? 0)" as NSString
        if let cached = Self.thumbnailCache.object(forKey: key) { return cached }
        guard let access else { return nil }
        let image = await Task.detached(priority: .utility) { () -> UIImage? in
            _ = access.ensureAccess()
            guard let source = CGImageSourceCreateWithURL(entry.url as CFURL, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixel,
                kCGImageSourceShouldCacheImmediately: true,
            ]
            guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                return nil
            }
            return UIImage(cgImage: thumbnail)
        }.value
        if let image { Self.thumbnailCache.setObject(image, forKey: key) }
        return image
    }

    func directoryStats(for url: URL) async -> DirectoryStats? {
        guard let access else { return nil }
        let service = FileService(access: access)
        return await Task.detached(priority: .utility) {
            service.directoryStats(url)
        }.value
    }

    // MARK: - Quick share

    func shareLatestChat() {
        guard isResolved else {
            waitForResolution { [weak self] in self?.shareLatestChat() }
            return
        }
        guard let access, let resourceURL else { showUnavailable(); return }
        let service = FileService(access: access)
        Task {
            do {
                let found = try await perform("正在定位最新聊天文件…") {
                    try service.latestChatFolder(resourceURL: resourceURL)
                }
                guard let found else { throw GTError.chatFolderMissing }
                guard !found.files.isEmpty else { throw GTError.emptyChatFolder(found.folder.name) }
                if found.files.count == 1 {
                    await stageAndShare(found.files)
                } else {
                    chatSelection = ChatSelectionPayload(folder: found.folder, files: found.files)
                }
            } catch {
                presentError(error)
            }
        }
    }

    func shareLatestProcess() {
        guard isResolved else {
            waitForResolution { [weak self] in self?.shareLatestProcess() }
            return
        }
        guard let access, let resourceURL else { showUnavailable(); return }
        let service = FileService(access: access)
        Task {
            do {
                let found = try await perform("正在定位最新流程文件…") {
                    try service.latestProcessFile(resourceURL: resourceURL)
                }
                guard let found else { throw GTError.noProcessFile }
                await stageAndShare([found])
            } catch {
                presentError(error)
            }
        }
    }

    func share(_ entries: [FileEntry]) {
        guard !entries.isEmpty else { return }
        Task { await stageAndShare(entries) }
    }

    func shareChatFiles(_ files: [FileEntry]) {
        chatSelection = nil
        Task {
            try? await Task.sleep(nanoseconds: 350_000_000)
            await stageAndShare(files)
        }
    }

    private func stageAndShare(_ files: [FileEntry]) async {
        guard let access else { showUnavailable(); return }
        let service = FileService(access: access)
        do {
            let staged = try await perform("正在准备分享…") {
                try service.stageForSharing(files.map(\.url))
            }
            cleanupShareStaging()
            shareStagingRoot = staged.stagingDir
            share = SharePayload(urls: staged.items)
        } catch {
            presentError(error)
        }
    }

    func finishShare() {
        share = nil
        let root = shareStagingRoot
        shareStagingRoot = nil
        Task {
            try? await Task.sleep(nanoseconds: 400_000_000)
            if let root {
                try? FileManager.default.removeItem(at: root)
            }
        }
    }

    // MARK: - Preview & info

    func preview(_ entry: FileEntry) {
        guard let access else { showUnavailable(); return }
        guard !entry.isDirectory else { return }
        let service = FileService(access: access)
        Task {
            do {
                let staged = try await perform("正在准备预览…") {
                    try service.stageForPreview(entry.url)
                }
                cleanupPreviewStaging()
                previewStagingRoot = staged.deletingLastPathComponent()
                previewURL = staged
            } catch {
                presentError(error)
            }
        }
    }

    func finishPreview() {
        previewURL = nil
        let root = previewStagingRoot
        previewStagingRoot = nil
        Task {
            try? await Task.sleep(nanoseconds: 500_000_000)
            if let root {
                try? FileManager.default.removeItem(at: root)
            }
        }
    }

    func showInfo(_ entry: FileEntry) {
        showInfo(forURL: entry.url)
    }

    func showInfo(forURL url: URL) {
        guard let access else { showUnavailable(); return }
        let service = FileService(access: access)
        Task {
            do {
                let info = try await perform("正在读取简介…") {
                    service.info(for: url)
                }
                self.info = InfoPayload(info: info)
            } catch {
                presentError(error)
            }
        }
    }

    // MARK: - Mutations

    func delete(_ entry: FileEntry) async -> Bool {
        guard let access, let documentsURL else { return false }
        let service = FileService(access: access)
        do {
            try await perform("正在删除…") {
                try service.delete(entry.url)
            }
            favorites.remove(relativePath: Format.relativePath(entry.url, from: documentsURL))
            dataVersion += 1
            return true
        } catch {
            presentError(error)
            return false
        }
    }

    func createFolder(in directory: URL) async -> Bool {
        guard let access else { return false }
        let service = FileService(access: access)
        do {
            _ = try await perform("正在新建文件夹…") {
                try service.createFolder(in: directory)
            }
            dataVersion += 1
            return true
        } catch {
            presentError(error)
            return false
        }
    }

    func rename(_ entry: FileEntry, to newName: String) async -> Bool {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != ".", trimmed != "..", !trimmed.contains("/"), !trimmed.contains(":") else {
            alert = AlertPayload(title: "名称无效", message: "名称不能为空，且不能包含「/」或「:」。")
            return false
        }
        guard trimmed != entry.name else { return true }
        guard let access, let documentsURL else { return false }
        let service = FileService(access: access)
        do {
            let newURL = try await perform("正在重命名…") {
                try service.rename(entry.url, to: trimmed)
            }
            if let newEntry = try? FileEntry(url: newURL) {
                favorites.rename(
                    from: Format.relativePath(entry.url, from: documentsURL),
                    to: Format.relativePath(newEntry.url, from: documentsURL),
                    name: newEntry.name
                )
            }
            dataVersion += 1
            return true
        } catch {
            presentError(error)
            return false
        }
    }

    // MARK: - Favorites

    func isFavorite(_ entry: FileEntry) -> Bool {
        guard let documentsURL else { return false }
        return favorites.contains(relativePath: Format.relativePath(entry.url, from: documentsURL))
    }

    func toggleFavorite(_ entry: FileEntry) {
        guard let documentsURL else { return }
        let relative = Format.relativePath(entry.url, from: documentsURL)
        if favorites.contains(relativePath: relative) {
            favorites.remove(relativePath: relative)
        } else {
            favorites.add(FavoriteItem(relativePath: relative, name: entry.name, isDirectory: entry.isDirectory, addedAt: Date()))
        }
    }

    func favoriteURL(_ item: FavoriteItem) -> URL? {
        guard let access, let documentsURL else { return nil }
        let url = documentsURL.appendingPathComponent(item.relativePath)
        guard access.ensureAccess() else { return nil }
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func favoriteEntry(_ item: FavoriteItem) -> FileEntry? {
        guard let access, let url = favoriteURL(item) else { return nil }
        return access.ensureAccess() ? (try? FileEntry(url: url)) : nil
    }

    // MARK: - Helpers

    func presentError(_ error: Error) {
        let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        alert = AlertPayload(title: "操作失败", message: message)
    }

    private func showUnavailable() {
        alert = AlertPayload(
            title: "无法访问广铁通文件",
            message: SandboxEscape.shared().statusDescription
        )
    }

    private func waitForResolution(_ retry: @escaping () -> Void) {
        Task {
            for _ in 0..<40 {
                if isResolved { break }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            retry()
        }
    }

    private func perform<T: Sendable>(_ text: String, _ operation: @escaping @Sendable () throws -> T) async throws -> T {
        isBusy = true
        busyText = text
        defer { isBusy = false }
        return try await Task.detached(priority: .userInitiated) {
            try operation()
        }.value
    }

    private func cleanupShareStaging() {
        if let shareStagingRoot {
            try? FileManager.default.removeItem(at: shareStagingRoot)
            self.shareStagingRoot = nil
        }
    }

    private func cleanupPreviewStaging() {
        if let previewStagingRoot {
            try? FileManager.default.removeItem(at: previewStagingRoot)
            self.previewStagingRoot = nil
        }
    }

    private static func clearAllStaging() {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return }
        try? FileManager.default.removeItem(at: caches.appendingPathComponent("GTShare", isDirectory: true))
    }

    #if DEBUG
    private static func demoRoot() -> URL? {
        guard let path = ProcessInfo.processInfo.environment["GT_DEMO_ROOT"] else { return nil }
        let url = URL(fileURLWithPath: path, isDirectory: true)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }
    #endif
}