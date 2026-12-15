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
        let value = try await client.call("hcm.model.meta", [
            "biz_type": "base",
            "model": model,
            "state": metaState ?? "vue",
            "state_params": stateParams(model: model, metaState: metaState),
        ])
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

    func stateParams(model: String, metaState: String?) -> [String: Any] {
        var sp: [String: Any] = ["model": model, "meta_params": "{}"]
        if let metaState { sp["meta_state"] = metaState }
        return sp
    }

    func list(model: String, filter: [String: Any] = [:], page: Int = 1, size: Int = 50, metaState: String? = nil, extra: [String: Any] = [:]) async throws -> [[String: Any]] {
        var params: [String: Any] = [
            "biz_type": "base",
            "model": model,
            "state": metaState ?? "vue",
            "state_params": stateParams(model: model, metaState: metaState),
            "filter_dict": filter,
            "page_index": page,
            "page_size": size,
        ]
        for (k, v) in extra { params[k] = v }
        let value = try await client.call("hcm.model.list", params)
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

    func signInMeta(state: String) async throws -> [String: Any] {
        let value = try await client.call("time.sign.in.meta", ["biz_type": "info", "model": NSNull(), "state": state])
        return (value as? [String: Any]) ?? [:]
    }

    func signInCreateInfo(state: String, caption: String, key: String) async throws -> [String: Any] {
        let sp: [String: Any] = [
            "model": "TimeSignIn", "nav_state": "vue", "c_model": "TimeSignIn",
            "meta_state": state, "caption": caption, "key": key, "base_object_str": "time.sign.in",
        ]
        let value = try await client.call("time.sign.in.get.create.info", [
            "model": NSNull(), "state": state, "context_param": ["state_params": sp],
        ])
        return (value as? [String: Any]) ?? [:]
    }

    func signInSubmit(info: [String: Any]) async throws -> Any {
        // Geo-check first (the web page does this before enabling the submit button)
        if let lat = info["latitude"] as? Double, let lng = info["longitude"] as? Double {
            _ = try? await geoCheck(latitude: lat, longitude: lng, accuracy: 30)
        }
        // Use client.call (WebView XHR channel) instead of callNative (URLSession)
        // so the anti-bot clearance cookies are attached by the browser context.
        var last: Error = HCMError.badResponse
        for action in ["time.sign.in.create", "workflow.instance.create.and.start.v3", "hcm.model.create", "time.sign.in.submit", "attend.signin.create"] {
            do {
                return try await client.call(action, ["model": "TimeSignIn", "info": info])
            } catch let error as HCMError {
                last = error
                if case .blocked = error {
                    await client.recover()
                    continue
                }
                // Server rejected this action; try the next one
                continue
            } catch {
                last = error
                continue
            }
        }
        throw last
    }

    func attendRecords(begin: String, end: String, employeeID: Int) async throws -> [[String: Any]] {
        let value = try await client.call("time.data.employee.list", [
            "begin_date": begin, "end_date": end, "employee_id": employeeID,
        ])
        if let rows = value as? [[String: Any]] { return rows }
        if let dict = value as? [String: Any], let rows = dict["list"] as? [[String: Any]] { return rows }
        return []
    }

    /// Reverse geocode via the enterprise's amap web key (client-side, no WAF).
    func reverseGeocode(latitude: Double, longitude: Double) async throws -> String {
        if let value = try? await client.call("location.info.get", [
            "longitude": longitude, "latitude": latitude, "extensions": false, "except": [20001, 300010],
        ]), let dict = value as? [String: Any] {
            if let address = dict["formatted_address"] as? String, !address.isEmpty { return address }
            if let address = dict["address"] as? String, !address.isEmpty { return address }
        }
        let auth = try await client.fetchAuth()
        let setting = (auth["company_setting"] as? [String: Any]) ?? [:]
        let map = (setting["MAP_SERVICE_CONFIG"] as? [String: Any]) ?? [:]
        let base = (map["base_setting"] as? [String: Any]) ?? [:]
        guard let key = base["amap_key"] as? String, !key.isEmpty else { throw HCMError.badResponse }
        let url = "https://restapi.amap.com/v3/geocode/regeo?location=\(longitude),\(latitude)&key=\(key)&extensions=base"
        let (data, _) = try await URLSession.shared.data(from: URL(string: url)!)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let regeo = obj["regeocode"] as? [String: Any],
              let address = regeo["formatted_address"] as? String else { throw HCMError.badResponse }
        return address
    }

    /// Nearby POIs / address candidates from amap regeo (extensions=all).
    func nearbyPlaces(latitude: Double, longitude: Double) async throws -> [String] {
        let auth = try await client.fetchAuth()
        let setting = (auth["company_setting"] as? [String: Any]) ?? [:]
        let map = (setting["MAP_SERVICE_CONFIG"] as? [String: Any]) ?? [:]
        let base = (map["base_setting"] as? [String: Any]) ?? [:]
        guard let key = base["amap_key"] as? String, !key.isEmpty else { throw HCMError.badResponse }
        let url = "https://restapi.amap.com/v3/geocode/regeo?location=\(longitude),\(latitude)&key=\(key)&extensions=all"
        let (data, _) = try await URLSession.shared.data(from: URL(string: url)!)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let regeo = obj["regeocode"] as? [String: Any] else { throw HCMError.badResponse }
        var out: [String] = []
        if let addr = regeo["formatted_address"] as? String, !addr.isEmpty { out.append(addr) }
        if let pois = regeo["pois"] as? [[String: Any]] {
            for poi in pois.prefix(8) {
                if let name = poi["name"] as? String, !name.isEmpty { out.append(name) }
            }
        }
        return out
    }

    struct Place: Identifiable {
        let id = UUID()
        let name: String
        let address: String
        let lat: Double
        let lng: Double
    }

    func searchPlaces(keyword: String) async throws -> [Place] {
        let auth = try await client.fetchAuth()
        let setting = (auth["company_setting"] as? [String: Any]) ?? [:]
        let map = (setting["MAP_SERVICE_CONFIG"] as? [String: Any]) ?? [:]
        let base = (map["base_setting"] as? [String: Any]) ?? [:]
        guard let key = base["amap_key"] as? String, !key.isEmpty else { throw HCMError.badResponse }
        let kw = keyword.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? keyword
        let url = "https://restapi.amap.com/v3/place/text?keywords=\(kw)&key=\(key)&offset=8"
        let (data, _) = try await URLSession.shared.data(from: URL(string: url)!)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let pois = obj["pois"] as? [[String: Any]] else { throw HCMError.badResponse }
        return pois.compactMap { p in
            guard let name = p["name"] as? String,
                  let loc = p["location"] as? String else { return nil }
            let parts = loc.split(separator: ",")
            guard parts.count == 2, let lng = Double(parts[0]), let lat = Double(parts[1]) else { return nil }
            return Place(name: name, address: p["address"] as? String ?? "", lat: lat, lng: lng)
        }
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
