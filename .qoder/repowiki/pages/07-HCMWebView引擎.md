# HCM WebView 引擎

> 文件: `GTGo/Services/HCM/HCMWebEngine.swift`

## 概述

隐藏 WKWebView，用于 DOM 桥接、WAF 对抗、页面加载。不显示在 UI 中，仅作为后台引擎。

## 初始化

```swift
@MainActor
class HCMWebEngine: NSObject {
    var webView: WKWebView?

    func attach() {
        let config = WKWebViewConfiguration()
        // 注入用户脚本 (document start)
        let script = WKUserScript(source: installCapture(), injectionTime: .atDocumentStart, forMainFrameOnly: false)
        config.userContentController.addUserScript(script)
        // 设置 WKNavigationDelegate + WKUIDelegate
        webView = WKWebView(frame: .zero, configuration: config)
        webView?.navigationDelegate = self
        webView?.uiDelegate = self
    }
}
```

## 用户脚本注入: installCapture()

### __navSeq 计数器

```javascript
window.__navSeq = 0;
// 每次页面加载 (document start) 递增
window.__navSeq++;
// 用于 extractDOM 等待页面真正加载完成
```

### __cap (fetch/XHR 捕获)

```javascript
window.__cap = { lastResponse: null, lastRequest: null, token: null };
// 拦截 fetch 和 XMLHttpRequest
// 记录最后的请求/响应、URL token (HKPQZIqe)
```

### __geoOverride (地理定位覆盖)

```javascript
// 从 localStorage 读取覆盖坐标
const override = JSON.parse(localStorage.getItem('__geoOverride') || 'null');
if (override) {
    navigator.geolocation.getCurrentPosition = function(success) {
        success({ coords: { latitude: override.lat, longitude: override.lng, accuracy: 10 } });
    };
}
```

## DOM 提取

### extractDOM(url:waitTokens:js:timeout:preJS:)

```swift
func extractDOM(url: String, waitTokens: [String], js: String, timeout: TimeInterval = 15, preJS: String? = nil) async throws -> String {
    // 1. 记录当前 __navSeq
    // 2. 加载 URL (如果有 preJS 先执行)
    // 3. 等待 __navSeq 增加 (新页面加载完成)
    // 4. 等待 waitTokens 中任一出现在页面文本中
    // 5. 执行 js 提取数据
    // 6. 返回提取结果
}
```

### clickAndExtract(clickText:waitTokens:js:timeout:)

```swift
func clickAndExtract(clickText: String, ...) async throws -> String {
    // 1. 在页面中查找包含 clickText 的元素并点击
    // 2. 等待新页面加载 + waitTokens
    // 3. 执行 js 提取
}
```

## 页面操作

| 方法 | 说明 |
|------|------|
| `loadLogin()` | 加载登录页 |
| `loadReset(mobile:)` | 加载密码重置页 |
| `captchaImage()` | 获取验证码图片 (base64) |
| `requestCode(mobile:)` | 请求发送验证码 |
| `submitCode(mobile:code:)` | 提交验证码登录 |
| `fillPassword(mobile:password:)` | 填充密码表单 |
| `currentTip()` | 获取当前页面提示信息 |
| `eval(js:)` | 执行任意 JS |
| `wait(for:)` | 等待条件 |
| `harvest()` | 收集页面数据 |
| `syncUserAgent()` | 同步 UA 到 URLSession |
| `setGeolocationOverride(lat:lng:)` | 设置地理定位覆盖 |
| `fetchAPI(url:method:body:)` | 通过 XHR 调用 API |

## WKNavigationDelegate

```swift
func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
    // 监控导航，同步 cookies
    decisionHandler(.allow)
}

func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    // 页面加载完成，更新状态
}
```

## WKUIDelegate

```swift
// 处理 alert/confirm/prompt
// iOS 18.4+ 文件选择面板 (WKOpenPanelParameters) → 已替换为 DataTransfer 注入
```

## 数据流

```
HCMSession/HCMDOMService
  → engine.extractDOM(url, waitTokens, js)
    → WKWebView load URL
    → wait __navSeq++
    → wait tokens in page text
    → evaluate js → return extracted data
  → parse result → update UI
```