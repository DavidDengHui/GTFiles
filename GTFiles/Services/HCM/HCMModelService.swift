import Foundation

struct HCMField: Identifiable {
    let key: String
    let label: String
    let type: String
    let required: Bool
    var id: String { key }
}

/// Thin native wrapper over the HCM model APIs (meta / list / get / create).
@MainActor
final class HCMModelService {
    static let shared = HCMModelService()
    private let client = HCMClient.shared

    func meta(model: String, metaState: String? = nil) async throws -> (fields: [HCMField], actions: [String], description: String) {
        var params: [String: Any] = ["model": model]
        if let metaState { params["meta_state"] = metaState }
        let value = try await client.call("hcm.model.meta", params)
        guard let dict = value as? [String: Any] else { return ([], [], "") }
        let raw = (dict["fields"] as? [[String: Any]]) ?? []
        let fields = raw.compactMap { item -> HCMField? in
            guard let key = item["key"] as? String else { return nil }
            let label = (item["name"] as? String) ?? (item["description"] as? String) ?? key
            return HCMField(key: key, label: label, type: (item["type"] as? String) ?? "string", required: (item["is_required"] as? Bool) ?? false)
        }
        let actions = ((dict["action"] as? [[String: Any]]) ?? []).compactMap { $0["key"] as? String }
        return (fields, actions, (dict["description"] as? String) ?? (dict["property"] as? [String: Any])?["description"] as? String ?? "")
    }

    func list(model: String, filter: [String: Any] = [:], page: Int = 1, size: Int = 50) async throws -> [[String: Any]] {
        let value = try await client.call("hcm.model.list", [
            "model": model,
            "filter_dict": filter,
            "page_index": page,
            "page_size": size,
        ])
        if let dict = value as? [String: Any] {
            if let rows = dict["list"] as? [[String: Any]] { return rows }
            if let rows = dict["rows"] as? [[String: Any]] { return rows }
        }
        if let rows = value as? [[String: Any]] { return rows }
        return []
    }

    func get(model: String, id: Int) async throws -> [String: Any] {
        let value = try await client.call("hcm.model.get", ["model": model, "id_": id])
        return (value as? [String: Any]) ?? [:]
    }

    func create(model: String, info: [String: Any]) async throws -> Any {
        try await client.call("hcm.model.create", ["model": model, "info": info])
    }
}
