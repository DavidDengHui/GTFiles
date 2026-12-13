import Foundation
import Combine

@MainActor
final class AppModel: ObservableObject {
    enum AccessMode: Equatable {
        case direct
        case bookmark
        case none
    }

    @Published private(set) var mode: AccessMode = .none
    @Published private(set) var isResolved = false
    @Published private(set) var accessLabel = "未授权"
    @Published private(set) var accessDetail = "选择“广铁通 2.0”文件夹后即可使用全部功能"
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
    var isAuthorized: Bool { mode != .none }

    func bootstrap() async {
        #if DEBUG
        if let demo = Self.demoRoot() {
            activate(FileAccess(baseURL: demo, bookmark: true), mode: .bookmark)
            isResolved = true
            return
        }
        #endif
        let direct = await Task.detached(priority: .userInitiated) { GuangtieAccess.findDirectContainer() }.value
        if let direct {
            activate(FileAccess(baseURL: direct, bookmark: false), mode: .direct)
        } else if let bookmark = GuangtieAccess.loadBookmark() {
            let candidate = FileAccess(baseURL: bookmark, bookmark: true)
            let readable = await Task.detached(priority: .userInitiated) {
                candidate.withOpen { (try? FileManager.default.contentsOfDirectory(atPath: bookmark.path)) != nil }
            }.value
            if readable {
                activate(candidate, mode: .bookmark)
            } else {
                GuangtieAccess.clearBookmark()
                deactivate()
            }
        } else {
            deactivate()
        }
        isResolved = true
    }

    func adoptFolder(_ url: URL) -> Bool {
        guard GuangtieAccess.storeBookmark(for: url) else {
            alert = AlertPayload(title: "无法保存授权", message: "请重新选择文件夹，或检查系统“文件”App 中的访问权限。")
            return false
        }
        let candidate = FileAccess(baseURL: url, bookmark: true)
        let hasResource = candidate.withOpen { FileManager.default.fileExists(atPath: candidate.resourceURL.path) }
        activate(candidate, mode: .bookmark)
        if !hasResource {
            alert = AlertPayload(
                title: "未找到 Resource 文件夹",
                message: "已授权该文件夹，但其中没有“Resource”。请确认选择的是广铁通 2.0 的根文件夹（名称通常为“广铁通 2.0”或“广铁通文件”）。"
            )
        }
        return hasResource
    }

    func rescanDirect() async {
        isBusy = true
        busyText = "正在检测直达访问…"
        defer { isBusy = false }
        let direct = await Task.detached(priority: .userInitiated) { GuangtieAccess.findDirectContainer() }.value
        if let direct {
            activate(FileAccess(baseURL: direct, bookmark: false), mode: .direct)
            alert = AlertPayload(title: "已启用直达访问", message: "可直接浏览广铁通 2.0 的完整应用目录。")
        } else {
            alert = AlertPayload(title: "未检测到直达访问", message: "当前设备不允许直接读取其他应用的容器，请使用“选择广铁通文件夹”的方式授权，全部功能同样可用。")
        }
    }

    func clearAccess() {
        GuangtieAccess.clearBookmark()
        deactivate()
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
        guard let access, let resourceURL else { promptSetup(); return }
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
        guard let access, let resourceURL else { promptSetup(); return }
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
        guard let access else { promptSetup(); return }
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
        guard let access else { promptSetup(); return }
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
        guard let access else { promptSetup(); return }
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
            alert = AlertPayload(title: "名称无效", message: "名称不能为空，且不能包含“/”或“:”。")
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
        return access.withOpen {
            FileManager.default.fileExists(atPath: url.path) ? url : nil
        }
    }

    func favoriteEntry(_ item: FavoriteItem) -> FileEntry? {
        guard let access, let url = favoriteURL(item) else { return nil }
        return access.withOpen { try? FileEntry(url: url) }
    }

    // MARK: - Helpers

    func presentError(_ error: Error) {
        let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        alert = AlertPayload(title: "操作失败", message: message)
    }

    private func promptSetup() {
        alert = AlertPayload(
            title: "需要先授权",
            message: "请先选择广铁通 2.0 的文件夹，获得读取其聊天与流程附件的权限。",
            actionTitle: "去授权",
            action: {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    AppRouter.shared.showAccessSetup = true
                }
            }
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

    private func activate(_ access: FileAccess, mode: AccessMode) {
        self.access = access
        self.mode = mode
        baseURL = access.baseURL
        documentsURL = access.withOpen { access.documentsURL }
        resourceURL = access.withOpen { access.resourceURL }
        switch mode {
        case .direct:
            accessLabel = "直达访问 · 完整应用目录"
        case .bookmark:
            accessLabel = "已授权 · \(access.baseURL.lastPathComponent)"
        case .none:
            break
        }
        accessDetail = access.baseURL.path
        isResolved = true
    }

    private func deactivate() {
        access = nil
        mode = .none
        accessLabel = "未授权"
        accessDetail = "选择“广铁通 2.0”文件夹后即可使用全部功能"
        baseURL = nil
        documentsURL = nil
        resourceURL = nil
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
