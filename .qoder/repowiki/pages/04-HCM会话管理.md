# HCM 会话管理

> 文件: `GTGo/Services/HCM/HCMSession.swift`

## 概述

`@MainActor ObservableObject`，管理考勤模块的完整生命周期。从登录态恢复到密码/验证码登录，到会话持久化与 cookie 管理。

## 阶段模型

```swift
enum Phase {
    case checking   // 正在检测已保存会话
    case login      // 需要登录
    case code       // 短信验证码输入
    case ready      // 已就绪
}
```

## 登录模式

```swift
enum LoginMode { case password, sms }
```

- 默认 `.password`（持久化到 UserDefaults `hcm.loginMode`）
- 密码模式不加载验证码图片
- 用户可手动切换到 SMS 模式

## Bootstrap 流程

```
init()
  → bootstrap()
    → engine.attach()  // 初始化 WKWebView
    → 设置闭包桥接 (client.webFetch, client.refreshClearance, client.syncCookies)
    → watchDebugInput()  // DEBUG: 监听 hcm_input.json 钩子
    → restoreSession()  // 尝试恢复登录态
    → 失败 → prepareLogin()  // 显示登录页
```

## restoreSession()

```
restoreSession()
  → client.restoreCookies()  // 恢复持久化 cookies
  → engine.loadLogin()       // WebView 加载登录页 (已有cookie)
  → client.recover()         // 404/412 → recoverClearance() → 重试1次
  → phase = .ready 或 .login
```

**覆盖安装不会丢失登录态**：cookies 持久化到 `Application Support/hcm_cookies.json`。

## prepareLogin()

```swift
func prepareLogin() {
    guard phase != .ready else { return }
    phase = .login
    engine.loadLogin()
    if loginMode == .sms {
        engine.requestCaptchaImage()  // 仅在SMS模式加载验证码
    }
}
```

## loginWithPassword()

1. 从 engine 获取 token (`__cap`)
2. `HCMPasswordLogin.submit(mobile:password:token:)` → 获取 session cookie
3. engine 注入 cookie → 从 engine success handler 传递 → client cookie jar
4. `client.recover()` → 验证登录态
5. `client.persistCookies()` → 持久化
6. phase = .ready

## SMS 登录流程

```
submitCode(mobile:code:)
  → engine.submitCode() → 获取 session
  → 同上恢复流程
```

## 账户操作

| 方法 | 说明 |
|------|------|
| `setMail(email:)` | 修改邮箱 (先 verify via get_auth) |
| `sendRebindCode(to:)` | 发送换绑验证码 |
| `submitRebind(code:)` | 提交换绑 |
| `changePassword(old:new:)` | 旧密码改密 |
| `loadAvatar()` | 加载头像 (`/hcm/img?index=<photo>&size=128`) |

## DEBUG 钩子

通过 `Documents/hcm_input.json` 触发：

| action | 说明 |
|--------|------|
| `pwdlogin` | 设置 mobile+UserDefaults, 恢复登录态 |
| `callnative` | 测试原生 API |
| `punch` | 构建 info + signInSubmit |
| `nav` | 页面导航 |
| `eval` | JS 求值 |
| `logout` | 退出登录 |
| `captureContracts` | 导出 API 合约 |
| `exportContracts` | 导出合约到文件 |

## 日志

```swift
SessionLogger.log("...")  // @MainActor 文件日志
```

## 外部驱动

```python
# /tmp/hcm/probe.py
payload = {"call": {"action": "punch", "params": {...}, "method": "POST"}}
with open(container + "/Documents/hcm_input.json", "w") as f:
    json.dump(payload, f)
# 等待 Documents/hcm_dump/call_punch.json
```