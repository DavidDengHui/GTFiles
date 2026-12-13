import Foundation
import Combine

@MainActor
final class DirectoryStatsStore: ObservableObject {
    @Published private(set) var stats: [String: DirectoryStats] = [:]

    private var pending: Set<String> = []

    func request(id: String, loader: @escaping () async -> DirectoryStats?) {
        guard stats[id] == nil, !pending.contains(id) else { return }
        pending.insert(id)
        Task {
            let result = await loader()
            pending.remove(id)
            if let result {
                stats[id] = result
            }
        }
    }

    func reset() {
        stats = [:]
        pending = []
    }
}
