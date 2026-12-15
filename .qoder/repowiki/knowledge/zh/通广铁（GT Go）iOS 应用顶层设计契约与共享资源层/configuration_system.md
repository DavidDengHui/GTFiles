## 概述

通广铁（GTGo）的配置系统完全采用 iOS 原生机制，未引入任何第三方配置框架或配置文件格式（无 YAML/TOML/JSON 运行时配置文件）。配置分为三个层面：**Xcode 构建时配置**（Info.plist + entitlements + PrivacyInfo）、**UserDefaults 运行时偏好**（通过 `@AppStorage` 与裸 `UserDefaults` 写入），以及**DEBUG 编译条件下的环境变量注入**。

## 构建时配置

### Info.plist（Config/Info.plist）

应用元数据的唯一声明入口，使用 Xcode 变量引用构建号与版本号：

- `CFBundleShortVersionString` → `$(MARKETING_VERSION)`
- `CFBundleVersion` → `$(CURRENT_PROJECT_VERSION)`
- `CFBundleIdentifier` → `$(PRODUCT_BUNDLE_IDENTIFIER)`
- `CFBundleDisplayName` 固定为「通广铁」
- `CFBundleURLSchemes` 注册 `gtgo` 自定义 URL scheme，用于从外部链接/快捷指令跳转到应用内具体功能
- `UIApplicationShortcutItems` 声明 4 个主屏幕快捷操作（最新聊天文件、最新流程附件、应用内搜索、我的收藏）
- `UILaunchScreen` 使用 Asset Catalog 中的 `LaunchBackground` 颜色
- `NSLocationWhenInUseUsageDescription` 声明考勤定位用途

版本号与构建号的实际值定义在 `GTGo.xcodeproj/project.pbxproj` 的 Debug/Release 配置中，例如 `MARKETING_VERSION = "2.7.3-beta.57"`、`CURRENT_PROJECT_VERSION = 57`。DESIGN.md 第 8 节规定了语义化版本规范：beta 阶段主版本号格式为 `主.次.修订-beta.构建号`，构建号只增不减。

### Entitlements（Config/GTGo.entitlements）

仅声明 `com.apple.security.application-groups` 为 `group.com.ddh.GTGo`，供沙箱逃逸模块（`SandboxEscape`）通过 App Group Caches 交换实现容器访问。构建脚本 `scripts/build_unsigned_ipa.sh` 在打包时使用 `codesign -f -s - --entitlements` 将此权限嵌入 ad-hoc 签名，确保侧载签名工具保留 App Group 注册。

### PrivacyInfo.xcprivacy

声明了 `NSPrivacyAccessedAPICategoryFileTimestamp`（文件时间戳访问，用于文件浏览排序）和 `NSPrivacyAccessedAPICategoryUserDefaults`（用户偏好存储），分别提供 `3B52.1`/`C617.1` 和 `CA92.1` 理由码。

## 运行时配置（UserDefaults）

所有持久化的用户偏好与运行时状态均通过 `UserDefaults.standard` 存储，未使用 Keychain 或自定义配置文件。键名按前缀非正式分组：

### HCM 考勤相关（键前缀 `hcm.`）

| 键 | 用途 | 存储方式 |
|---|---|---|
| `hcm.ua` | 隐藏 WebView 引擎生成的 User-Agent 字符串，由 `HCMWebEngine` 写入，`HCMClient` 读取 | `UserDefaults.standard.set/string(forKey:)` |
| `hcm.mobile` | 用户手机号，`HCMSession` 登录成功后持久化，启动时恢复 | `UserDefaults.standard.string/set` |
| `hcm.loginMode` | 登录模式（`password` 或 `sms`），`HCMSession.loginMode` 的 `didSet` 自动写入 | `UserDefaults.standard.set` |
| `hcm.devMode` | 开发者模式开关，控制 API 日志写入和 HCM 数据 dump | `@AppStorage("hcm.devMode")` |

`hcm.devMode` 是一个跨模块共享的开关——`AttendanceView` 和 `HCMSettingsView` 均通过 `@AppStorage("hcm.devMode")` 读写，`HCMClient.log()` 方法在 `guard UserDefaults.standard.bool(forKey: "hcm.devMode")` 为 false 时跳过日志写入。

### 文件浏览相关（键前缀 `gt.`）

| 键 | 用途 | 存储方式 |
|---|---|---|
| `gt.sortKey` | 文件浏览器排序字段，默认 `"date"` | `@AppStorage("gt.sortKey")` |
| `gt.sortAscending` | 排序方向，默认 `false`（降序） | `@AppStorage("gt.sortAscending")` |
| `gt.gridMode` | 列表/网格视图切换，默认 `false`（列表） | `@AppStorage("gt.gridMode")` |

这三个键仅在 `BrowserView.swift` 中使用。

### 文件访问与沙箱相关

| 键 | 用途 | 存储方式 |
|---|---|---|
| `GTAccountScope` | 当前激活的账户范围，`nil` 表示全部账户。`AppModel.accountScope` 在 init 时从 UserDefaults 恢复，变更时写入或 `removeObject` | `UserDefaults.standard.string/set/removeObject` |
| `GTContainerPath` | `SandboxEscape` 缓存的广铁通 2.0 容器路径，通过 worse_query 技术发现后持久化，下次启动时作为第一优先级尝试 | `NSUserDefaults.standardUserDefaults stringForKey:/setObject:` |

### Cookie 持久化

`HCMClient` 在 `init()` 时从 `~/Library/Application Support/hcm_cookies.json` 恢复持久化的 cookies，每当 cookies 变更时调用 `persistCookies()` 写入该文件。这使应用重启后无需重新登录即可恢复 HCM 会话。

## DEBUG 环境变量

所有环境变量仅在 `#if DEBUG` 编译条件下生效，通过 `ProcessInfo.processInfo.environment` 读取，Release 构建中完全不存在：

| 变量 | 用途 | 使用位置 |
|---|---|---|
| `GT_DEMO_ROOT` | 覆盖容器根路径，指向本地 Demo 目录。若未设置则回退到 `Bundle.main.url(forResource: "DemoContainer")` | `AppModel.demoRoot()` |
| `GT_DEMO_SCREEN` | 启动后自动跳转到指定页面（`browser`、`search`、`favorites`、`settings`、`attendance` 等） | `GTGoApp.applyDebugRouteIfNeeded()`、`AttendanceView.applyDebugRoute()` |
| `GT_DEMO_QUERY` | 预填充搜索关键词 | `SearchView.query` 初始化 |

## 硬编码常量

- **HCM 服务端地址**：`HCMClient.host = "https://wxd209e8d8d56cf2bf.hcmcloud.cn"`，连同 `loginURL`、`homeURL` 均为 `static let` 常量
- **主题色板**：`Theme.swift` 中以 `static let` 定义的 9 个颜色常量（accent、deepBlue、teal、indigo、amber、green、red、brown、purple）

## 架构特点与约束

- 无集中式配置管理类或 plist 加载层——每个模块自行读取需要的 UserDefaults 键，未通过依赖注入统一
- HCM 模块的密码（`HCMPasswordLogin`）使用 Security framework（`kSecAttrKeyTypeRSA`）进行 RSA 公钥加密传输，但不使用 Keychain 存储凭据
- 构建脚本 `scripts/build_unsigned_ipa.sh` 通过 `xcodebuild -showBuildSettings` 读取版本号并命名 IPA 为 `GTGo-{beta|release}-{版本}-{构建号}.ipa`
- 通过 `GT_DEMO_ROOT` 环境变量 + `DemoContainer` Bundle 资源，DEBUG 构建可在 Mac 上通过 `/var/mobile/Containers/...` 模拟路径进行无设备调试