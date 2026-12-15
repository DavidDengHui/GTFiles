# HCM 瑞数 WAF 对抗详解

> 关键技术: `GTGo/Services/HCM/HCMClient.swift`, `GTGo/Services/HCM/HCMWebEngine.swift`

## 瑞数 WAF 架构

HCM 云 (hcmcloud.cn) 部署了瑞数信息 (River Security) 的 Botgate WAF，通过以下机制防止自动化访问：

### 1. $_ts 挑战

```javascript
// 页面加载时，WAF JS 注入 $_ts 挑战
// 浏览器必须执行 JS 计算 challenge response
// 生成 clearance cookie (如 FSSBBIl1UgzbN7N80S, FSSBBIl1UgzbN7N80T)
```

### 2. 每请求 URL Token (HKPQZIqe)

```
// 前端 JS 在每次 XHR/fetch 请求时
// 生成 HKPQZIqe token 并附加到 URL query 参数
// 例: /hcm/api/time.sign.in.meta?HKPQZIqe=a5QZ0JqAqWmLNsTpEwzUCRzoxbfm_gtF-...
```

### 3. Clearance Cookies

```
// WAF 验证通过后设置 clearance cookies
// 必须同步到 URLSession 的 HTTPCookieStorage
// 否则原生请求返回 412 (Precondition Failed)
```

## GT Go 的对抗策略

### 双通道架构

```
┌─────────────────────────────────────────────────┐
│  隐藏 WKWebView (HCMWebEngine)                   │
│  ├── 执行 WAF JS → $_ts 挑战通过                 │
│  ├── 生成 HKPQZIqe token                        │
│  ├── 获得 clearance cookies                     │
│  └── DOM 操作 (表单填充/点击/提取)               │
├─────────────────────────────────────────────────┤
│  原生 URLSession (HCMClient)                     │
│  ├── 使用同步的 clearance cookies                │
│  ├── 使用同步的 UA                               │
│  ├── 高效 API 调用 (get_auth, meta, list)        │
│  └── RequestGate 限流 + 重试                     │
└─────────────────────────────────────────────────┘
```

### Cookie 同步流程

```
WebView 获得 clearance cookies
  → client.syncCookies() 闭包
    → WKWebsiteDataStore.httpCookieStore.getAllCookies
    → HTTPCookieStorage.shared.setCookie
  → URLSession 现在带有 WAF clearance
```

### 412 恢复流程

```
原生请求返回 412
  → client.recoverClearance()
    → syncCookies() (WebView → URLSession)
    → 通知 engine 重新加载页面
    → 等待 $_ts 挑战完成
    → syncCookies() 反向同步
    → 重试原请求
```

### UA 同步

```swift
func syncUserAgent() {
    // WKWebView 的 UA → URLSession 的 UA
    // 确保两者一致，避免 WAF 指纹不匹配
}
```

## 已知问题

### beta62 引擎通道修复（2026-12-15）

- **引擎会话**：WKWebView Cookie 仓库独立于 URLSession。密码登录改为引擎表单优先（浏览器持有会话），并对老会话做 Cookie 回灌（pushCookiesToEngine）
- **业务 URL 形态**：裸路径 `/hcm/api/<action>`，无 `app_type=service`、无 `api_name`；WAF JS 自动追加 HKPQZIqe（query+header）
- **签名页面上下文**：引擎必须停在具体业务页（打卡页），裸 SPA 壳上 POST 405
- **同步 XHR**：注入的异步 XHR 命中率低，改用同步 XHR（实测 200）
- **微信 UA**：wx 域名业务接口偏好 MicroMessenger UA，引擎全程统一使用
- **随机 4xx/5xx**：边缘对连续请求随机拦截（403/404/500/501/502/503/504/505）。缓解：短重试 2 次 + 整页重载换新 HTTP/2 连接再试一次

### 打卡 API 直连修复 (2026-12-15)

**根因确认**: `signInSubmit` 使用 `callNative`（URLSession 直连），缺少瑞数 WAF 的每请求 URL Token (HKPQZIqe)。

**修复**: `signInSubmit` 从 `callNative` 改为 `client.call()`，并增加 `geoCheck` 前置校验。完整序列：geoCheck → fieldGeoCheck → create，check_result 回传。

**打卡页 meta_state 修正**: 真实系统签到用 `punch_vue` / `time_punch_in`，外勤用 `fieldwork_vue` / `time_field_in`。

### 响应解密（beta60 修复）

新版 dynamic 响应 = 双层 base64 + AES(固定 IV `fedcba0987654321`) + 直接 JSON。`HCMCrypto.decode` 已兼容新旧两种格式。


### 随机 4xx/5xx

原生业务 API 调用随机返回 404/405/500/501/502/503/504/505，原因不明：
- 可能是 WAF 对原生请求的额外检测
- 可能是服务器负载均衡问题
- 缓解: RequestGate 5次指数退避重试

### WebSocket 提交

```
// 提交/取消操作可能走 WebSocket
GET /hcm/web_socket/ → 405 (IIS 不支持代理 WebSocket 升级)
GET /hcm/web_socket/ → 504 (网关超时)

// mitmproxy 无法捕获 WS 帧 (response hook 不触发)
// 需要 websocket_message hook
// 手机可能绕过代理直连 WS
```

### 地理定位覆盖

```javascript
// Vue 打卡页依赖微信 JS-SDK 获取位置
// 非微信环境无法获取 → 使用 localStorage 覆盖
localStorage.setItem('__geoOverride', JSON.stringify({lat: 28.15, lng: 113.03}))
// document start 用户脚本读取并覆盖 navigator.geolocation
```

## RequestGate 限流

```swift
actor RequestGate {
    let interval: TimeInterval = 0.35   // 最小请求间隔
    let maxRetries = 5                   // 最大重试次数
    let backoffFactor = 2.0              // 指数退避

    // 重试条件: status >= 400 或 空200
    // 退避: interval * pow(backoffFactor, retryCount)
    // 0.35s → 0.7s → 1.4s → 2.8s → 5.6s
}
```

## 调试工具

### mitmproxy 抓包

```bash
# 启动代理 (Mac)
mitmdump -s capture_addon.py --listen-host 0.0.0.0 --listen-port 8080

# 手机设置代理: Mac_IP:8080
# 安装 mitmproxy CA 证书 (mitm.it)
# 操作 HCM 网页 → 捕获请求/响应
```

### capture_addon.py

```python
# HTTP response hook → capture.jsonl
# WebSocket message hook → ws.jsonl
# 记录: method, url, req_body, status, resp_body
```

### 模拟器 DEBUG 钩子

```python
# /tmp/hcm/probe.py
# 通过 hcm_input.json 触发 HCMSession 方法
# 输出到 Documents/hcm_dump/call_<action>.json
```