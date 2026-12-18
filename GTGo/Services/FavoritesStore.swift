import Foundation
import Combine

@MainActor
final class FavoritesStore: ObservableObject {
    @Published private(set) var items: [FavoriteItem] = []

    private let fileURL: URL

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let directory = support.appendingPathComponent("GTGo", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        fileURL = directory.appendingPathComponent("favorites.json")
        load()
    }

    func contains(relativePath: String) -> Bool {
        items.contains { $0.relativePath == relativePath }
    }

    func add(_ item: FavoriteItem) {
        guard !contains(relativePath: item.relativePath) else { return }
        items.insert(item, at: 0)
        save()
    }

    func remove(relativePath: String) {
        guard contains(relativePath: relativePath) else { return }
        items.removeAll { $0.relativePath == relativePath }
        save()
    }

    func rename(from oldPath: String, to newPath: String, name: String) {
        guard let index = items.firstIndex(where: { $0.relativePath == oldPath }) else { return }
        items[index].relativePath = newPath
        items[index].name = name
        save()
    }

    func move(relativePath: String, to index: Int) {
        guard let from = items.firstIndex(where: { $0.relativePath == relativePath }) else { return }
        let dest = max(0, min(index, items.count - 1))
        guard dest != from else { return }
        let item = items.remove(at: from)
        items.insert(item, at: dest)
        save()
    }

    func clear() {
        items = []
        save()
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        items = (try? JSONDecoder().decode([FavoriteItem].self, from: data)) ?? []
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        guard let data = try? encoder.encode(items) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
