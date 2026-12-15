import Foundation

/// Native URLSession client for the HCM open-api. Cookies (including the
/// anti-bot clearance minted by HCMWebEngine) live in HTTPCookieStorage.shared
/// and are persisted so a relaunch does not require a new login.
final class HCMClient {
    static let shared = HCMClient()

    /// Two public entry points to the same HCM backend. The wx-prefixed
    /// domain is the official WeChat H5 entry; gzrailway is the CDN-fronted
    /// mirror. "auto" sticks to the last host that worked and falls back to
    /// the other on network errors.
    static let hosts: [String: String] = [
        "wx": "https://wxd209e8d8d56cf2bf.hcmcloud.cn",
        "railway": "https://hcm.gzrailway.com.cn",
    ]
    static var hostMode: String {
        UserDefaults.standard.string(forKey: "hcm.hostMode") ?? "auto"
    }
    private static var activeKey: String {
        get {
            if hostMode == "wx" || hostMode == "railway" { return hostMode }
            return UserDefaults.standard.string(forKey: "hcm.activeHost") ?? "wx"
        }
        set { UserDefaults.standard.set(newValue, forKey: "hcm.activeHost") }
    }
    static var host: String { hosts[activeKey] ?? hosts["wx"]! }
    static var loginURL: String { host + "/hcm/login?v=1797172954762&mode=GETCODE" }
    static var homeURL: String { host + "/#/index" }

    static func isHCMDomain(_ domain: String) -> Bool {
        domain.contains("hcmcloud.cn") || domain.contains("gzrailway.com.cn")
    }

    /// Switch to the other host (auto mode only). Returns false when the
    /// mode pins a single host or the session is already on the target.
    static func failoverHost() -> Bool {
        guard hostMode == "auto" else { return false }
        let other = activeKey == "wx" ? "railway" : "wx"
        guard let _ = hosts[other] else { return false }
        activeKey = other
        return true
    }

    /// Pin the host (settings). Passing "auto" keeps the last known-good.
    static func setHostMode(_ mode: String) {
        UserDefaults.standard.set(mode, forKey: "hcm.hostMode")
        if mode == "wx" || mode == "railway" { activeKey = mode }
    }

    private let session: URLSession
    private let store = HTTPCookieStorage.shared
    private var refreshClearance: (() async -> Bool)?

    /// Must match the web engine's UA: the anti-bot clearance cookie is bound
    /// to the client that minted it.
    var userAgent: String? = UserDefaults.standard.string(forKey: "hcm.ua")
    var dynamicKey: String?
    var syncCookies: (() async -> Void)?
    var webFetch: ((String, String, String?) async throws -> (Int, String))?
    /// Reloads the engine's business page; a fresh navigation gets a clean
    /// HTTP/2 connection because the edge poisons the whole connection after
    /// it starts answering 4xx/5xx to signed API streams.
    var reloadPage: (() async -> Void)?
    private let gate = RequestGate()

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

    /// Whether a previous session left cookies behind; without them a 412 is
    /// just the first-launch challenge and refreshing would waste a load.
    var hasSessionCookies: Bool {
        (store.cookies ?? []).contains { Self.isHCMDomain($0.domain) }
    }

    // MARK: - Cookies

    func adopt(cookies: [HTTPCookie]) {
        for cookie in cookies { store.setCookie(cookie) }
        persistCookies()
    }

    func clearCookies() {
        for cookie in store.cookies ?? [] where Self.isHCMDomain(cookie.domain) {
            store.deleteCookie(cookie)
        }
        persistCookies()
    }

    private func persistCookies() {
        let list = (store.cookies ?? []).filter { Self.isHCMDomain($0.domain) }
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

    func call(_ action: String, _ params: [String: Any] = [:], method: String = "POST", retryOnBlock: Bool = true, allowRefresh: Bool = true, failoverRetried: Bool = false, reloadRetries: Int = 0) async throws -> Any {
        // Business actions are served on the bare /hcm/api/<action> route; the
        // WAF JS signs (and appends its HKPQZIqe token to) whatever URL the
        // page requests. ?app_type=service, ?model= and api_name in the body
        // are service-gateway shapes the web page never sends — the gateway
        // answers 405/403/501 for business actions reached that way.
        let body = try JSONSerialization.data(withJSONObject: HCMCrypto.encode(params: params, dynamicKey: dynamicKey))
        if let webFetch {
            let path = "/hcm/api/" + action
            let bodyString = String(data: body, encoding: .utf8)
            let (status, text) = try await gate.run { try await webFetch(path, method, bodyString) }
            log(action: action, status: status, text: text)
            if status == 412 {
                if retryOnBlock {
                    await recoverClearance()
                    return try await call(action, params, method: method, retryOnBlock: false, allowRefresh: allowRefresh, failoverRetried: failoverRetried, reloadRetries: reloadRetries)
                }
                throw HCMError.blocked
            }
            // Edge flakiness: after the first 4xx/5xx the whole HTTP/2
            // connection tends to keep failing. Reload the business page to
            // get a fresh connection, then try again (twice at most).
            if reloadRetries < 2, [403, 404, 500, 501, 502, 503, 504, 505].contains(status), let reloadPage {
                await reloadPage()
                return try await call(action, params, method: method, retryOnBlock: false, allowRefresh: false, failoverRetried: failoverRetried, reloadRetries: reloadRetries + 1)
            }
            if status == 0 && !failoverRetried && Self.failoverHost() {
                // Network-level failure (engine XHR error): try the mirror host
                // once, minting clearance for it through the engine reload.
                await recoverClearance()
                return try await call(action, params, method: method, retryOnBlock: false, allowRefresh: false, failoverRetried: true, reloadRetries: reloadRetries)
            }
            await syncCookies?()
            return try unwrap(data: Data(text.utf8), action: action)
        }
        var req = URLRequest(url: URL(string: Self.host + "/hcm/api/" + action)!)
        req.httpMethod = method
        req.httpBody = body
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        req.setValue(Self.host + "/hcm/v/", forHTTPHeaderField: "Referer")
        req.setValue(Self.host, forHTTPHeaderField: "Origin")
        if let ua = userAgent { req.setValue(ua, forHTTPHeaderField: "User-Agent") }

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: req)
        } catch let error as URLError {
            #if DEBUG
            Self.dumpFailure(action: action, error: error)
            #endif
            if !failoverRetried, Self.failoverHost(), [.timedOut, .cannotConnectToHost, .cannotFindHost, .networkConnectionLost, .dnsLookupFailed, .secureConnectionFailed].contains(error.code) {
                await recoverClearance()
                return try await call(action, params, method: method, retryOnBlock: false, allowRefresh: false, failoverRetried: true)
            }
            throw error
        } catch {
            #if DEBUG
            Self.dumpFailure(action: action, error: error)
            #endif
            throw error
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 412 {
            if retryOnBlock {
                await syncCookies?()
                return try await call(action, params, method: method, retryOnBlock: false, allowRefresh: allowRefresh)
            }
            if allowRefresh, let refresh = refreshClearance, await refresh() {
                try? await Task.sleep(nanoseconds: 800_000_000)
                return try await call(action, params, method: method, retryOnBlock: false, allowRefresh: false)
            }
            throw HCMError.blocked
        }
        persistCookies()
        #if DEBUG
        dumpRaw(action: action, status: status, data: data, response: response)
        #endif
        return try unwrap(data: data, action: action)
    }

    /// 引擎通道是否已就绪（webFetch 在 HCMSession.bootstrap 后可用）。
    var isEngineArmed: Bool { webFetch != nil }

    /// 可见页面 XHR 代理：body 为页面已加密的信封原文，原样经引擎通道发出，
    /// 让页面级接口也享受与原生通道一致的 JSL 签名与连接环境。带 412 清障与
    /// 4xx/5xx 换连接重试（与 call() 相同的韧性逻辑）。
    func proxyRaw(path: String, method: String, body: String?) async -> (Int, String) {
        // meta 救援：页面直连 meta 常被网关拒（404/405），但引擎按真实参数
        // 可稳定 200。先用页面自己的加密参数解密后重取；响应回明文 JSON
        // （页面加密层与原生 dynamicKey 不一致时解密会失败）。
        if path.hasSuffix(".meta"), let bodyString = body,
           let outer = (try? JSONSerialization.jsonObject(with: Data(bodyString.utf8))) as? [String: Any],
           let params = HCMCrypto.decode(body: outer, dynamicKey: dynamicKey) {
            let action = path.replacingOccurrences(of: "/hcm/api/", with: "")
            if let value = try? await call(action, params),
               let dict = value as? [String: Any],
               let data = try? JSONSerialization.data(withJSONObject: dict),
               let text = String(data: data, encoding: .utf8) {
                log(action: path, status: 200, text: "meta-rescue-plain")
                await syncCookies?()
                return (200, text)
            }
        }
        if let webFetch {
            var didReload = false
            var last: (Int, String) = (0, "")
            for _ in 0..<3 {
                let result = (try? await gate.run { try await webFetch(path, method, body) }) ?? (0, "")
                last = result
                log(action: path, status: result.0, text: result.1)
                if result.0 == 412 {
                    await recoverClearance()
                    continue
                }
                if [403, 404, 500, 501, 502, 503, 504, 505].contains(result.0), !didReload, let reloadPage {
                    didReload = true
                    await reloadPage()
                    continue
                }
                await syncCookies?()
                return result
            }
            await syncCookies?()
            return last
        }
        var req = URLRequest(url: URL(string: Self.host + path)!)
        req.httpMethod = method
        if let body { req.httpBody = Data(body.utf8) }
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        req.setValue(Self.host + "/hcm/v/", forHTTPHeaderField: "Referer")
        req.setValue(Self.host, forHTTPHeaderField: "Origin")
        if let ua = userAgent { req.setValue(ua, forHTTPHeaderField: "User-Agent") }
        guard let (data, response) = try? await session.data(for: req) else { return (0, "") }
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, String(data: data, encoding: .utf8) ?? "")
    }

    func get(_ path: String, retryOnBlock: Bool = true, allowRefresh: Bool = true) async throws -> Any {        if let webFetch {
            let (status, text) = try await gate.run { try await webFetch("/hcm/api/" + path, "GET", nil) }
            log(action: path, status: status, text: text)
            if status == 412 {
                if retryOnBlock {
                    await recoverClearance()
                    return try await get(path, retryOnBlock: false, allowRefresh: allowRefresh)
                }
                throw HCMError.blocked
            }
            await syncCookies?()
            return try unwrap(data: Data(text.utf8), action: path)
        }
        let url = Self.host + "/hcm/api/" + path
        var req = URLRequest(url: URL(string: url)!)
        req.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        req.setValue(Self.host + "/hcm/v/", forHTTPHeaderField: "Referer")
        if let ua = userAgent { req.setValue(ua, forHTTPHeaderField: "User-Agent") }
        let (data, response) = try await session.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 412 {
            if retryOnBlock {
                await syncCookies?()
                return try await get(path, retryOnBlock: false, allowRefresh: allowRefresh)
            }
            if allowRefresh, let refresh = refreshClearance, await refresh() {
                try? await Task.sleep(nanoseconds: 800_000_000)
                return try await get(path, retryOnBlock: false, allowRefresh: false)
            }
            throw HCMError.blocked
        }
        persistCookies()
        #if DEBUG
        dumpRaw(action: path, status: status, data: data, response: response)
        #endif
        return try unwrap(data: data, action: path)
    }

    #if DEBUG
    private static func dumpFailure(action: String, error: Error) {
        let ns = error as NSError
        var info: [String: Any] = ["domain": ns.domain, "code": ns.code, "desc": ns.localizedDescription]
        for (k, v) in ns.userInfo {
            info["ui_\(k)"] = String(describing: v)
        }
        Self.dump("fail_\(action.replacingOccurrences(of: "/", with: "_"))", info)
    }

    private func dumpRaw(action: String, status: Int, data: Data, response: URLResponse?) {
        let name = action.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "?", with: "_")
        var info: [String: Any] = ["status": status, "ua": userAgent ?? "", "body": String(data: data.prefix(1500), encoding: .utf8) ?? ""]
        if let http = response as? HTTPURLResponse {
            info["location"] = http.value(forHTTPHeaderField: "Location") ?? ""
            info["url"] = http.url?.absoluteString ?? ""
        }
        Self.dump("raw_\(name)", info)
    }
    #endif

    private func unwrap(data: Data, action: String) throws -> Any {
        guard !data.isEmpty else { return [String: Any]() }
        guard let obj = try? JSONSerialization.jsonObject(with: data) else {
            throw HCMError.badResponse
        }
        var payload = obj
        if let dict = obj as? [String: Any], dict["hcm_param"] != nil {
            guard let decoded = HCMCrypto.decode(body: dict, dynamicKey: dynamicKey) else { throw HCMError.crypto }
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

    /// Plain GET/POST for the server-rendered auth pages (no envelope).
    func getRaw(_ path: String) async throws -> Data {
        var req = URLRequest(url: URL(string: Self.host + path)!)
        if let ua = userAgent { req.setValue(ua, forHTTPHeaderField: "User-Agent") }
        let (data, response) = try await session.data(for: req)
        persistCookies()
        if let http = response as? HTTPURLResponse, http.statusCode == 412 {
            await recoverClearance()
            let (retry, _) = try await session.data(for: req)
            persistCookies()
            return retry
        }
        return data
    }

    func recoverClearance() async {
        await syncCookies?()
        if let refresh = refreshClearance { _ = await refresh() }
    }

    func recover() async { await recoverClearance() }

    func decodePublic(_ data: Data, action: String) throws -> Any {
        try unwrap(data: data, action: action)
    }

    @discardableResult
    func postForm(_ path: String, body: String) async throws -> Data {
        var req = URLRequest(url: URL(string: Self.host + path)!)
        req.httpMethod = "POST"
        req.httpBody = Data(body.utf8)
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue(Self.host + "/hcm/login?mode=PWD", forHTTPHeaderField: "Referer")
        if let ua = userAgent { req.setValue(ua, forHTTPHeaderField: "User-Agent") }
        let (data, response) = try await session.data(for: req)
        persistCookies()
        if let http = response as? HTTPURLResponse, http.statusCode == 412 {
            await recoverClearance()
            let (retry, _) = try await session.data(for: req)
            persistCookies()
            return retry
        }
        return data
    }

    /// Native URLSession call with the transfer envelope (no web engine).
    func callNative(_ action: String, _ params: [String: Any] = [:]) async throws -> (Int, String) {
        var merged = params
        merged["api_name"] = action
        let body = try JSONSerialization.data(withJSONObject: HCMCrypto.encode(params: merged, dynamicKey: dynamicKey))
        let modelQuery = (merged["model"] as? String).map { "&model=\($0)" } ?? ""
        var req = URLRequest(url: URL(string: Self.host + "/hcm/api/" + action + "?app_type=service" + modelQuery)!)
        req.httpMethod = "POST"
        req.httpBody = body
        req.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Content-Type")
        req.setValue(Self.host + "/hcm/v/", forHTTPHeaderField: "Referer")
        if let ua = userAgent { req.setValue(ua, forHTTPHeaderField: "User-Agent") }
        let (data, response) = try await session.data(for: req)
        persistCookies()
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        return (status, String(data: data, encoding: .utf8) ?? "")
    }

    func callRaw(_ action: String, _ params: [String: Any] = [:]) async throws -> (Int, String) {
        // Same shape as `call`'s business route so debug replays match the
        // real page requests exactly.
        let body = try JSONSerialization.data(withJSONObject: HCMCrypto.encode(params: params, dynamicKey: dynamicKey))
        let modelQuery = (params["model"] as? String).map { "?model=\($0)" } ?? ""
        let path = "/hcm/api/" + action + modelQuery
        guard let webFetch else { throw HCMError.badResponse }
        return try await webFetch(path, "POST", String(data: body, encoding: .utf8))
    }

    private func log(action: String, status: Int, text: String) {
        guard UserDefaults.standard.bool(forKey: "hcm.devMode") else { return }
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let url = dir.appendingPathComponent("api_log.txt")
        let line = "\(Date()) \(action) -> \(status) \(text.prefix(160).replacingOccurrences(of: "\n", with: " "))\n"
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            try? handle.close()
        } else {
            try? line.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    // MARK: - Account

    /// get_auth is reliably served to native clients; use URLSession so session
    /// restore works before the hidden engine has loaded a page.
    func getNative(_ path: String) async throws -> Any {
        var req = URLRequest(url: URL(string: Self.host + "/hcm/api/" + path)!)
        req.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        req.setValue(Self.host + "/hcm/v/", forHTTPHeaderField: "Referer")
        if let ua = userAgent { req.setValue(ua, forHTTPHeaderField: "User-Agent") }
        let (data, response) = try await session.data(for: req)
        persistCookies()
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 412 { throw HCMError.blocked }
        return try unwrap(data: data, action: path)
    }

    func fetchAuth() async throws -> [String: Any] {
        let value = try await getNative("auth/get_auth?app_type=service&v=\(Int(Date().timeIntervalSince1970))")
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

/// Serializes API calls with spacing and retries transient edge failures
/// (the deployment's load balancer returns random 404/405/502/503/504/505
/// under burst load; the web client succeeds because it issues few calls).
private actor RequestGate {
    private var last: Date = .distantPast
    func run(_ work: @escaping () async throws -> (Int, String)) async throws -> (Int, String) {
        var attempt = 0
        while true {
            let wait = max(0, 0.35 - Date().timeIntervalSince(last))
            if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
            last = Date()
            let (status, text) = try await work()
            let transient = status >= 400 || (status == 200 && text.isEmpty)
            if !transient || attempt >= 2 { return (status, text) }
            attempt += 1
            try? await Task.sleep(nanoseconds: UInt64(0.4 * pow(2.0, Double(attempt)) * 1_000_000_000))
        }
    }
}
