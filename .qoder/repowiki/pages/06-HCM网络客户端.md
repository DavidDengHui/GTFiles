# HCM 网络客户端

> 文件: `GTGo/Services/HCM/HCMClient.swift`

## 概述

URLSession 网络客户端，管理 HCM 原生 API 调用，处理 WAF 对抗、cookie 持久化、请求限流与失败重试。

## 初始化

```swift
init(session: URLSession = .shared)
```

使用 `HTTPCookieStorage.shared` 管理 cookies。

## 请求类型

| 方法 | 传输策略 | 说明 |
|------|---------|------|
| `call(action:params:method:)` | DOM桥接 + 限流重试 | 通过 WebView fetch/XHR 调用 |
| `get(path:params:)` | DOM桥接 | GET 请求 |
| `getNative(path:params:)` | URLSession | 原生 GET (用于 get_auth 等可靠 API) |
| `callNative(action:params:)` | URLSession (envelope) | 原生 POST, dynamic 加密 |
| `callRaw(action:body:)` | URLSession (raw JSON) | 不加密 POST |
| `postForm(path:body:)` | URLSession (form) | 表单 POST (登录用) |
| `getRaw(path:params:)` | URLSession (raw) | 原始 GET |

## callNative 请求构建

```
1. 构建 params: {action, params_json}
2. HCMCrypto.encode(params, dk) → {"hcm_transfer_strategy":"dynamic","hcm_param":"..."}
3. JSON.stringify → POST body
4. URL: /hcm/api/ + URL token (HKPQZIqe)
5. Content-Type: application/json
```

## RequestGate Actor

限流器，控制请求间隔和失败重试：

```swift
actor RequestGate {
    private let interval: TimeInterval = 0.35  // 请求间隔
    private let maxRetries = 5                  // 最大重试
    private let backoffFactor = 2.0             // 指数退避因子

    func wait() async {
        // 确保距上次请求 >= 0.35s
    }

    func retry(after status: Int) async -> Bool {
        // status >= 400 或空200 → 指数退避重试
        // delay = interval * pow(backoffFactor, retryCount)
        // 超过 maxRetries → false
    }
}
```

## Cookie 持久化

```
Application Support/hcm_cookies.json

[{
  "name": "xxx",
  "value": "yyy",
  "domain": "hcmcloud.cn",
  "path": "/",
  "expiresDate": 1234567890.0,  // epoch (非 NSDate, 防崩溃)
  ...
}]
```

- `persistCookies()`: HTTPCookieStorage → JSON → 文件
- `restoreCookies()`: 文件 → JSON → HTTPCookieStorage
- `syncCookies()`: URLSession → WebView (闭包注入)
- `deleteCookies()`: 清空 + 删除文件

## WAF 对抗

### 瑞数 $_ts 挑战

```swift
func recoverClearance() async -> Bool {
    // 1. syncCookies() 同步 URLSession cookies 到 WebView
    // 2. 通知 engine 重新加载页面
    // 3. 等待 $_ts 挑战完成 + HKPQZIqe token 生成
    // 4. syncCookies() 反向同步
}
```

### URL Token (HKPQZIqe)

- 由 WebView 内的前端 JS 生成
- 作为 URL query 参数附加到每个 POST 请求
- 原生 URLSession 缺少 token → 412 (Precondition Failed)
- 通过 `syncCookies` + `recoverClearance` 同步

## 日志

```swift
func log(_ message: String, level: LogLevel = .info) {
    guard hcm.devMode else { return }
    // 写入 Documents/api_log.txt
}
```

## 错误处理

```swift
enum HCMClientError: Error {
    case notAuthenticated
    case requestFailed(Int, String)
    case decryptFailed
    case timeout
    case gateExhausted
}

// callNative 返回 (status: Int, text: String)
// status 0 = 成功
// status -1 = 解密失败
// status -2 = 超时
// status >= 400 = HTTP 错误 + 响应体
```

## 调用链示例

```
HCMSession.loginWithPassword()
  → HCMClient.recover()
    → callNative("get_auth", [:])
      → encode(params, dk) → POST body
      → URLSession POST → 200 → decode → get new dk
  → callNative("hcm.model.meta", [...])
      → encode → POST → 412 → recoverClearance() → retry → 200
```