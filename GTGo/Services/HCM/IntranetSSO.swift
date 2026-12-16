import Foundation
import WebKit

/// 内网直连（aTrust 隧道）支持：
/// 1. 从广铁通容器读取 eteams 会话 Cookie（Library/Cookies/Cookies.binarycookies，
///    沙箱逃逸授权后可直接读）；
/// 2. 构造官方 SSO 链：10.160.11.239:8000/api/secondev/app/identify/setToken
///    → 10.160.15.80/hcm/api/auth/login_by_sso → 内网打卡页（与广铁通内置流程一致，
///    运行日志实证：官方 App 打卡完全绕开公网瑞数 WAF）；
/// 3. 把 eteams Cookie 注入 WKWebView 共享 Cookie 库，让重定向链在页面内自行完成。
enum IntranetSSO {
    static let emobileBundleID = "com.weaver.emobile10"
    static let eteamsHost = "10.160.11.239"
    static let eteamsPort = 8000
    static let hcmHost = "10.160.15.80"

    /// 与 HCMWebViewPage.fieldworkPath 相同的外勤表单导航路径（本副本避免跨隔离访问）。
    static let fieldworkPath = "/hcm/v/#/common_model_nav/info?_menu_id=_HB5_MTA0MzMhMTAwODIxITExMjUzOQ%3D%3D&model=_HB5_VGltZVNpZ2aJbg%3D%3D&nav_state=_HB5_dnVl&c_model=_HB5_VGltZVNpZ2aJbg%3D%3D&meta_state=_HB5_ZmllbGR3b3JrX3Z1ZQ%3D%3D&caption=_HB5_JUU1JUE0JTk2JUU1JThCJUE0&key=_HB5_dGltZV9z!WVsZF9pbg%3D%3D&base_object_str=_HB5_dGltZS5zaWduLmlu"

    struct EteamsCookie {
        let domain: String
        let name: String
        let value: String
    }



    /// 读取 eteams 会话 Cookie：在 binarycookies 中定位 ETEAMSID 记录，
    /// 取其后紧随的 \0 结尾值；并回溯校验同记录里的域名为 eteams 主机。
    /// 容器路径由调用方传入（AppModel 已解析授权，避免重复触发容器扫描）。
    static func readEteamsCookie(in root: URL) -> EteamsCookie? {
        let file = root.appendingPathComponent("Library/Cookies/Cookies.binarycookies")
        guard let data = try? Data(contentsOf: file), data.count > 8 else { return nil }
        let needle = Data("ETEAMSID\u{0}".utf8)
        guard let range = data.range(of: needle) else { return nil }
        let valueStart = range.upperBound
        guard valueStart < data.count else { return nil }
        var valueEnd = valueStart
        while valueEnd < data.count, data[valueEnd] != 0 { valueEnd += 1 }
        guard valueEnd > valueStart, valueEnd - valueStart < 512 else { return nil }
        let value = String(data: data[valueStart..<valueEnd], encoding: .utf8) ?? ""
        guard !value.isEmpty else { return nil }
        // 向前 512 字节内应出现 eteams 主机（cookie 记录内的域名串）。
        let backStart = max(0, range.lowerBound - 512)
        let back = data[backStart..<range.lowerBound]
        guard let backText = String(data: back, encoding: .utf8),
              backText.contains(eteamsHost) else { return nil }
        return EteamsCookie(domain: eteamsHost, name: "ETEAMSID", value: value)
    }

    /// 官方 App 打卡同款 SSO 链（双层百分号编码与运行日志一致）。
    static func ssoEntryURL() -> String {
        let workPage = "http://\(hcmHost)" + Self.fieldworkPath
        let enc1 = workPage.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? workPage
        let sso = "http://\(hcmHost)/hcm/api/auth/login_by_sso?sso=customer_sso&next=\(enc1)"
        let enc2 = sso.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? sso
        return "http://\(eteamsHost):\(eteamsPort)/api/secondev/app/identify/setToken?appname=hcm&url=\(enc2)"
    }

    /// 注入 eteams Cookie 到共享 WKWebView Cookie 库（与内网页签同域）。
    @MainActor
    static func seed(_ cookie: EteamsCookie) async {
        var props: [HTTPCookiePropertyKey: Any] = [
            .domain: cookie.domain,
            .path: "/",
            .name: cookie.name,
            .value: cookie.value,
        ]
        props[.init("HttpOnly")] = "TRUE"
        guard let httpCookie = HTTPCookie(properties: props) else { return }
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            WKWebsiteDataStore.default().httpCookieStore.setCookie(httpCookie) {
                cont.resume()
            }
        }
    }
}
