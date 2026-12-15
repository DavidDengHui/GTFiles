# HCM 密码登录

> 文件: `GTGo/Services/HCM/HCMPasswordLogin.swift`

## 概述

密码登录表单提交，处理 HCM 登录页面的密码认证流程。

## 登录流程

```swift
static func submit(mobile: String, password: String, token: String) async throws -> String {
    // POST /hcm/login (form data)
    // Content-Type: application/x-www-form-urlencoded

    let body = [
        "mode": "PASSWORD",
        "mobile": mobile,
        "password": password,
        "_token": token  // 从 __cap 获取
    ]
}
```

## URL 编码陷阱

```swift
// 错误: base64 的 '+' 在 .urlQueryAllowed 中未被转义
// 正确: 使用严格 unreserved CharacterSet
private static let formCharset: CharacterSet = {
    var allowed = CharacterSet.alphanumerics
    allowed.insert(charactersIn: "-._~")  // RFC 3986 unreserved
    return allowed
}()

func formEncode(_ dict: [String: String]) -> String {
    dict.compactMap { k, v in
        guard let key = k.addingPercentEncoding(withAllowedCharacters: formCharset),
              let val = v.addingPercentEncoding(withAllowedCharacters: formCharset) else { return nil }
        return "\(key)=\(val)"
    }.joined(separator: "&")
}
```

## 错误处理

```swift
enum PasswordLoginError: Error {
    case invalidResponse
    case wrongPassword
    case accountLocked
    case captchaRequired
}

// 解析服务器响应:
// 成功 → 返回 session cookie (Set-Cookie)
// 失败 → 解析错误提示信息
```

## 与 HCMSession 的集成

```swift
// HCMSession.loginWithPassword()
func loginWithPassword(_ password: String) async {
    let token = await engine.harvest().token  // 从 __cap 获取
    let result = try await HCMPasswordLogin.submit(
        mobile: mobile,
        password: password,
        token: token
    )
    // 处理 Set-Cookie → HTTPCookieStorage
    // restoreSession → phase = .ready
}
```