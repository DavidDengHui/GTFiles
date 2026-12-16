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

    /// hcm.model.list shaped exactly like the site's Vue pages (extra_property
    /// meta_state + sorts + biz_type list), used by the native list screens.
    func modelList(model: String, metaState: String, filter: [String: Any] = [:], sorts: [[String: Any]] = [], pageSize: Int = 50) async throws -> [[String: Any]] {
        let filterParams: [String: Any] = [
            "model": model,
            "meta_state": metaState,
            "filter_dict": filter,
            "page_index": 1,
            "page_size": pageSize,
            "show_fields_key": [],
        ]
        let params: [String: Any] = [
            "model": model,
            "filter_dict": filter,
            "page_index": 1,
            "page_size": pageSize,
            "extra_property": [
                "state": metaState,
                "sorts": sorts,
                "filter_params": filterParams,
            ],
            "biz_type": "list",
        ]
        let value = try await client.call("hcm.model.list", params)
        if let dict = value as? [String: Any] {
            if let rows = dict["list"] as? [[String: Any]] { return rows }
            if let rows = dict["rows"] as? [[String: Any]] { return rows }
        }
        if let rows = value as? [[String: Any]] { return rows }
        return []
    }

    /// Month attendance rows (AttendData: date / shift / result.desc).
    func attendMonth(begin: String, end: String, employeeID: Int) async throws -> [[String: Any]] {
        try await modelList(
            model: "AttendData",
            metaState: "emp_self_vue",
            filter: ["employee_id": employeeID, "date": ["gte": begin, "lte": end]],
            pageSize: 200
        )
    }

    /// Day detail rows (AttendDataDetail: attend_i.name / begin_time / end_time).
    func attendDayDetail(date: String, employeeID: Int) async throws -> [[String: Any]] {
        try await modelList(
            model: "AttendDataDetail",
            metaState: "emp_self_vue",
            filter: ["date": date, "employee_id": employeeID],
            sorts: [["key": "begin_time", "type": "asc"]]
        )
    }

    /// Punch rows for a day (PunchRecord: punch_time / punch_point / approve_state).
    func punchDayList(date: String, employeeID: Int) async throws -> [[String: Any]] {
        try await modelList(
            model: "PunchRecord",
            metaState: "emp_self_vue",
            filter: [
                "punch_time": ["gte": date + " 00:00:00", "lte": date + " 23:59:59"],
                "date": date,
                "employee_id": employeeID,
                "approve_state": [1, 2],
                "state": ["lt": 5],
            ],
            sorts: [["key": "punch_time", "type": "asc"]]
        )
    }

    /// Generic application list for the model screens (补签/休假/出差/考勤确认).
    func applyList(model: String, metaState: String, month: String? = nil) async throws -> [[String: Any]] {
        var filter: [String: Any] = [:]
        if model == "U_Attendance_summary_sheet", let month {
            filter["u_month"] = month
        }
        return try await modelList(
            model: model,
            metaState: metaState,
            filter: filter,
            sorts: [["key": model == "U_Attendance_summary_sheet" ? "u_month" : "create_time", "type": "desc"]]
        )
    }

    /// Materializes the monthly attendance summary sheet like the web page
    /// does before listing it (private action, best effort).
    func refreshSummarySheet(month: String) async throws {
        _ = try await client.call("private.auto_fresh_attendance_summary_sheet_new", [
            "month": month, "u_month": month,
        ])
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

    /// The site's punch payload uses one geo object in several places; build
    /// it exactly like the Vue page does so the server accepts the create.
    static func geoPayload(latitude: Double, longitude: Double, accuracy: Double, timestamp: Int, address: String) -> [String: Any] {
        [
            "lat": latitude,
            "lng": longitude,
            "accuracy": accuracy,
            "timestamp": timestamp,
            "type": 0,
            "icon": "icon-location",
            "address": address,
            "latitude": latitude,
            "longitude": longitude,
            "information": [
                "origin_geo": [
                    "source": "wechat",
                    "coord_type": "gps",
                    "location": [
                        "lat": latitude, "lng": longitude, "accuracy": accuracy,
                        "locate": ["lat": latitude, "lng": longitude],
                    ],
                ],
            ],
            "gps": true,
        ]
    }

    /// Range check per point; returns the server's `result` (success/matchtype).
    func fieldGeoCheck(fieldwork: Bool, latitude: Double, longitude: Double, accuracy: Double, address: String) async throws -> [String: Any] {
        let ts = Int(Date().timeIntervalSince1970 * 1000)
        let position = Self.geoPayload(latitude: latitude, longitude: longitude, accuracy: accuracy, timestamp: ts, address: address)
        let action = fieldwork ? "time.sign.in.field.geo.check" : "time.sign.in.punch.geo.check"
        let value = try await client.call(action, ["position": position, "timestamp": ts])
        return (value as? [String: Any]) ?? [:]
    }

    /// 会话密钥对位：服务端只认最近一次 get_auth 签发的密钥，页面实例
    /// 启动/重载都会换掉它；优先采用页面实例自己嗅探到的密钥（与页面共存），
    /// 仅在没有页面密钥时才自己 get_auth（会把页面顶掉，属最后手段）。
    private func alignSessionKey() async {
        await HCMSession.shared.pullPageDk()
        if (HCMClient.shared.dynamicKey ?? "").count < 16,
           let info = try? await client.fetchAuth() {
            client.dynamicKey = info["dk"] as? String
        }
    }

    /// Submit a punch. Mirrors the real page: geo check first (the create
    /// payload must carry its check_result/hash), then time.sign.in.create
    /// with the full geo_location object. All calls go through the WebView
    /// XHR channel (client.call) because the WAF token is minted there.
    func signInSubmit(fieldwork: Bool, latitude: Double, longitude: Double, accuracy: Double, address: String, remark: String) async throws -> [String: Any] {
        await alignSessionKey()
        // The WeChat shell arms the edge by fetching a JS-SDK signature right
        // before punching; without it the create endpoint treats the client
        // as a bot and the edge answers 403/5xx.
        let pageURL = HCMClient.host + "/hcm/v/"
        if let encoded = pageURL.addingPercentEncoding(withAllowedCharacters: .alphanumerics) {
            _ = try? await client.get("wx_js_sign?url=" + encoded)
        }
        _ = try? await geoCheck(latitude: latitude, longitude: longitude, accuracy: accuracy)
        let checkRoot = try await fieldGeoCheck(fieldwork: fieldwork, latitude: latitude, longitude: longitude, accuracy: accuracy, address: address)
        let checkResult = (checkRoot["result"] as? [String: Any]) ?? checkRoot
        let matched = (checkResult["success"] as? Bool) ?? false
        let ts = Int(Date().timeIntervalSince1970 * 1000)
        let geo = Self.geoPayload(latitude: latitude, longitude: longitude, accuracy: accuracy, timestamp: ts, address: address)
        let info: [String: Any] = [
            "timezone": "Asia/Shanghai",
            "offset_minutes": 480,
            "sign_type": fieldwork ? "fieldwork" : "punch",
            "images": "",
            "geo_location": geo,
            "timestamp": ts,
            "check_result": checkResult,
            "is_match_location": matched,
            "match_location": NSNull(),
            "match_type": checkResult["match_type"] ?? checkResult["matchtype"] ?? 0,
            "location_address": address,
            "description": remark,
            "hash": Self.randomHex32(),
        ]
        let state = fieldwork ? "fieldwork_vue" : "punch_vue"
        let value = try await client.call("time.sign.in.create", [
            "model": NSNull(), "state": state, "info": info,
        ])
        return (value as? [String: Any]) ?? [:]
    }

    static func randomHex32() -> String {
        (0..<16).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
    }

    /// 调试用：只执行定位校验链（geocheck + field.geo.check），不产生打卡记录。
    func dryGeoChain(latitude: Double, longitude: Double, accuracy: Double) async throws -> String {
        await alignSessionKey()
        _ = try? await geoCheck(latitude: latitude, longitude: longitude, accuracy: accuracy)
        let root = try await fieldGeoCheck(
            fieldwork: true,
            latitude: latitude,
            longitude: longitude,
            accuracy: accuracy,
            address: ""
        )
        return String(String(describing: root).prefix(400))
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
