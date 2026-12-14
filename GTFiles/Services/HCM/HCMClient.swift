import Foundation

/// Native URLSession client for the HCM open-api. Cookies (including the
/// anti-bot clearance minted by HCMWebEngine) live in HTTPCookieStorage.shared
/// and are persisted so a relaunch does not require a new login.
final class HCMClient {
    static let shared = HCMClient()

    static let host = "https://wxd209e8d8d56cf2bf.hcmcloud.cn"
    static let loginURL = host + "/hcm/login?v=1797172954762&mode=GETCODE"
    static let homeURL = host + "/#/index"

    private let session: URLSession
    private let store = HTTPCookieStorage.shared
    private var refreshClearance: (() async -> Bool)?

    private static var cookieFile: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("hcm_cookies.json")
    }

    init() {
        let cfg = URLSessionConfiguration.default
        cfg.httpCookieStorage = HTTPCookieStorage.shared
        cfg.httpShouldSetCookies = true
        cfg.httpCookieAcceptPolicy = .always
        cfg.timeoutIntervalForRequest = 40
        session = URLSession(configuration: cfg)
        restoreCookies()
    }

    func setClearanceRefresher(_ block: @escaping () async -> Bool) {
        refreshClearance = block
    }

    // MARK: - Cookies

    func adopt(cookies: [HTTPCookie]) {
        for cookie in cookies { store.setCookie(cookie) }
        persistCookies()
    }

    func clearCookies() {
        for cookie in store.cookies ?? [] where cookie.domain.contains("hcmcloud.cn") {
            store.deleteCookie(cookie)
        }
        persistCookies()
    }

    private func persistCookies() {
        let list = (store.cookies ?? []).filter { $0.domain.contains("hcmcloud.cn") }
        let props: [[String: Any]] = list.map { cookie in
            var item: [String: Any] = [:]
            for (key, value) in cookie.properties ?? [:] {
                if let s = value as? String {
                    item[key.rawValue] = s
                } else if let n = value as? NSNumber {
                    item[key.rawValue] = n
                } else if let d = value as? Date {
                    item[key.rawValue] = d.timeIntervalSince1970
                }
            }
            return item
        }
        guard JSONSerialization.isValidJSONObject(props),
              let data = try? JSONSerialization.data(withJSONObject: props) else { return }
        try? data.write(to: Self.cookieFile, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private func restoreCookies() {
        guard let data = try? Data(contentsOf: Self.cookieFile),
              let props = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return }
        for item in props {
            var cleaned: [HTTPCookiePropertyKey: Any] = [:]
            for (k, v) in item {
                if k == HTTPCookiePropertyKey.expires.rawValue, let t = v as? Double {
                    cleaned[.expires] = Date(timeIntervalSince1970: t)
                } else {
                    cleaned[HTTPCookiePropertyKey(k)] = v
                }
            }
            cleaned.removeValue(forKey: .maximumAge)
            if let cookie = HTTPCookie(properties: cleaned) { store.setCookie(cookie) }
        }
    }

    // MARK: - Requests

    func call(_ action: String, _ params: [String: Any] = [:], retryOnBlock: Bool = true) async throws -> Any {
        var merged = params
        merged["api_name"] = action
        var url = Self.host + "/hcm/api/" + action
        if let model = merged["model"] as? String, !model.isEmpty {
            url += "?model=" + model
        }
        let body = try JSONSerialization.data(withJSONObject: HCMCrypto.encode(params: merged))
        var req = URLRequest(url: URL(string: url)!)
        req.httpMethod = "POST"
        req.httpBody = body
        req.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        req.setValue(Self.host + "/hcm/v/", forHTTPHeaderField: "Referer")
        req.setValue(Self.host, forHTTPHeaderField: "Origin")

        let (data, response) = try await session.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 412 {
            if retryOnBlock, let refresh = refreshClearance, await refresh() {
                return try await call(action, params, retryOnBlock: false)
            }
            throw HCMError.blocked
        }
        persistCookies()
        return try Self.unwrap(data: data, action: action)
    }

    func get(_ path: String, retryOnBlock: Bool = true) async throws -> Any {
        let url = Self.host + "/hcm/api/" + path
        var req = URLRequest(url: URL(string: url)!)
        req.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        req.setValue(Self.host + "/hcm/v/", forHTTPHeaderField: "Referer")
        let (data, response) = try await session.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 412 {
            if retryOnBlock, let refresh = refreshClearance, await refresh() {
                return try await get(path, retryOnBlock: false)
            }
            throw HCMError.blocked
        }
        persistCookies()
        return try Self.unwrap(data: data, action: path)
    }

    private static func unwrap(data: Data, action: String) throws -> Any {
        guard let obj = try? JSONSerialization.jsonObject(with: data) else {
            throw HCMError.badResponse
        }
        var payload = obj
        if let dict = obj as? [String: Any], dict["hcm_param"] != nil {
            guard let decoded = HCMCrypto.decode(body: dict) else { throw HCMError.crypto }
            payload = decoded
        }
        if let dict = payload as? [String: Any] {
            if let success = dict["success"] as? Bool, !success {
                throw HCMError.server((dict["message"] as? String) ?? "操作失败")
            }
            if let result = dict["result"] { return result }
        }
        return payload
    }

    // MARK: - Account

    func fetchAuth() async throws -> [String: Any] {
        let value = try await get("auth/get_auth?app_type=service&v=\(Int(Date().timeIntervalSince1970))")
        guard let dict = value as? [String: Any] else { throw HCMError.badResponse }
        return dict
    }

    #if DEBUG
    static func dump(_ name: String, _ value: Any) {
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys]) else { return }
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("hcm_dump")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? data.write(to: dir.appendingPathComponent(name + ".json"))
    }
    #endif
}
