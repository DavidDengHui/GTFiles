import Foundation
import CryptoKit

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

    /// Configured attendance points (name / address / radius or polygon).
    func attendanceLocations() async throws -> [[String: Any]] {
        try await list(model: "AttendLocation", size: 100)
    }

    /// Server-side range check; response carries the matched point and the
    /// configured locations with their distance/radius.
    func geoCheck(latitude: Double, longitude: Double, accuracy: Double) async throws -> [String: Any] {
        let ts = Int(Date().timeIntervalSince1970 * 1000)
        let raw = "\(latitude)\(longitude)\(accuracy)\(ts)hcm cloud"
        let hash = Insecure.MD5.hash(data: Data(raw.utf8)).map { String(format: "%02x", $0) }.joined()
        let value = try await client.call("attend.signin.geocheck.without.regeo", [
            "latitude": latitude, "longitude": longitude, "accuracy": accuracy,
            "timestamp": ts, "hash": hash,
        ])
        return (value as? [String: Any]) ?? [:]
    }

    func shift(date: String, employeeID: Int) async throws -> [String: Any] {
        let value = try await client.call("time.schedule.get.employee.datetime.shift", [
            "date_time": date, "employee_id": employeeID,
        ])
        return (value as? [String: Any]) ?? [:]
    }

    func create(model: String, info: [String: Any]) async throws -> Any {
        try await client.call("hcm.model.create", ["model": model, "info": info])
    }
}
