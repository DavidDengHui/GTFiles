## 概述

通广铁（GTGo）的配置系统完全采用 iOS 原生机制，未引入第三方配置框架或 YAML/TOML/JSON 运行时配置文件。配置分为四层：**Xcode 构建时配置**（Info.plist + entitlements + PrivacyInfo）、**UserDefaults 功能开关与快捷菜单**、**UserDefaults 模块级运行时偏好**，以及**DEBUG 编译条件下的环境变量注入**。

## 构建时配置

### Info.plist（Config/Info.plist）

应用元数据的声明入口，版本号与构建号使用 Xcode 变量引用：

- `CFBundleShortVersionString` → `$(MARKETING_VERSION)`，`CFBundleVersion` → `$(CURRENT_PROJECT_VERSION)`，`CFBundleIdentifier` → `$(PRODUCT_BUNDLE_IDENTIFIER)`
- `CFBundleDisplayName` / `CFBundleName` 固定为「通广铁」
- `CFBundleURLTypes` 注册两个 scheme：`gtgo` 与 `blink`，`CFBundleURLName` 为 `com.ddh.GTGo`
- `LSApplicationQueriesSchemes` 声明 `localdevvpn`；`NSBonjourServices` 声明 `_remotepairing-pairable-host._tcp`
- `UIBackgroundModes` 声明 `location`；`PrivacyInfo` 之外另有三条用途说明：`NSLocationWhenInUseUsageDescription`、`NSLocationAlwaysAndWhenInUseUsageDescription`、`NSLocalNetworkUsageDescription`
- `UILaunchScreen` 使用 Asset Catalog 的 `LaunchBackground` 颜色
- **不再包含 `UIApplicationShortcutItems`**：主屏幕快捷项改为运行时由 `ShortcutMenuStore.apply()` 写入 `UIApplication.shared.shortcutItems`，AppDelegate 在 `didFinishLaunching` 中调用它，RootView 在 `onAppear` 与 `scenePhase == .active` 时重新应用

版本号为 `MARKETING_VERSION = "3.0-beta.73"`、`CURRENT_PROJECT_VERSION = 73`（`project.pbxproj` 的 Debug/Release 两处一致）。DESIGN.md 第 8 节规定版本格式 `主.次.修订-beta.构建号`，并规定构建号只增不减、发版时同步更新 MARKETING_VERSION 与 CURRENT_PROJECT_VERSION。

### Entitlements（Config/GTGo.entitlements）

仅声明 `com.apple.security.application-groups` = `group.com.ddh.GTGo`，供 `SandboxEscape` 通过 App Group Caches 交换实现容器访问。构建脚本以 ad-hoc 签名嵌入该 entitlements，确保侧载签名工具保留 App Group 注册。

### PrivacyInfo.xcprivacy

声明 `NSPrivacyAccessedAPICategoryFileTimestamp`（理由码 `3B52.1`、`C617.1`）与 `NSPrivacyAccessedAPICategoryUserDefaults`（`CA92.1`），`NSPrivacyTracking` 为 false、不收集数据类型。

## 运行时配置（UserDefaults）

所有持久化偏好与运行时状态均通过 `UserDefaults.standard` 存储（对应隐私清单中的 UserDefaults 理由码），未使用 Keychain 或自定义配置文件。键名按前缀分组。

### 功能开关与 Tab（文件 Features/Settings/TabFeatureFlags.swift）

| 键 | 用途 | 存储方式 |
|---|---|---|
| `gt.tab.files.enabled` | 文件 Tab 开关（tag 0） | `AppTab.storageKey`，`isEnabled()` 读取 |
| `gt.tab.attendance.enabled` | 考勤 Tab 开关（tag 1） | 同上 |
| `gt.tab.web.enabled` | 人资 Tab 开关（tag 2） | 同上 |
| `gt.tab.location.enabled` | 位置 Tab 开关（tag 3） | 同上 |

`AppTab.isEnabled()` 在键不存在时默认返回 `true`（`object(forKey:) as? Bool ?? true`）。设置 Tab 不参与开关，固定为 `TabFeatureFlags.settingsTabTag = 4`。`TabFeatureFlags.firstEnabledTag` 返回首个启用 Tab 的 tag，作为 `RootView.selectedTab` 初值；`validateAtLeastOneEnabled()` 提供「至少一个启用」判断。`SettingsDashboardView` 中关闭最后一个功能开关时弹出「至少保留一个功能」提示并回滚，这是 UI 层的实际约束。

### 快捷菜单（Features/Settings/ShortcutMenuView.swift）

| 键 | 用途 | 存储方式 |
|---|---|---|
| `gt.shortcutMenu` | 主屏幕快捷项的有序 action 原始值数组 | `ShortcutMenuStore.enabledActions`（`stringArray`/`set`） |

`ShortcutAction` 枚举定义 11 种 action（latestChat、latestProcess、latestChatImage、search、favorites、browse、attendance、calendar、web、punch、location），`shortcutType` 形如 `com.ddh.GTGo.action.<rawValue>`；`requiredTab` 声明每个 action 依赖的功能 Tab。默认列表为 `[.latestChat, .latestProcess, .search, .favorites]`。写入时 `ShortcutMenuStore.apply()` 过滤掉依赖 Tab 被禁用的 action，再重建 `UIApplicationShortcutItem` 列表；编辑界面 `ShortcutMenuSettingsView` 的 `add()` 在数量达到 `maxCount = 4` 时拒绝新增并提示，依赖禁用 Tab 的 action 不可加入（来源：`add()` 与 `isDisabledByFeatureFlag()` 实现）。AppDelegate 启动时按 `shortcutType` 反解 `ShortcutAction`：有 `PendingAction` 的经 `AppRouter.shared.enqueue` 入队，其余（attendance/calendar/web/punch/location）转为 `gtgo://<path>` URL 打开。

### HCM 考勤相关（键前缀 `hcm.`）

| 键 | 用途 | 存储方式 |
|---|---|---|
| `hcm.ua` | 隐藏 WebView 生成的 User-Agent，`HCMWebEngine` 写入，`HCMClient` 读取 | `UserDefaults.standard.string/set` |
| `hcm.mobile` | 手机号，登录成功后持久化，启动时恢复 | `string/set` |
| `hcm.loginMode` | 登录模式（`password`/`sms`），`HCMSession.loginMode` 的 `didSet` 写入 | `set` |
| `hcm.devMode` | 开发者模式：控制 API 日志与 HCM 数据 dump | `@AppStorage("hcm.devMode")` |
| `hcm.hostMode` | 服务端选择 `auto`/`wx`/`railway`，由设置页写入 | `@AppStorage` + `HCMClient.setHostMode` |
| `hcm.activeHost` | auto 模式下最后一次可用域名（`wx`/`railway`） | `UserDefaults.standard.string/set` |

`hcm.hostMode` 与 `hcm.devMode` 为跨模块共享键：`SettingsDashboardView`、`HCMSettingsView`、`AttendanceView`、`HCMClient` 均读写同一键；`HCMClient.log()` 在 `hcm.devMode` 为 false 时跳过日志写入。

### 文件浏览相关（键前缀 `gt.`，仅 BrowserView 使用）

| 键 | 默认值 | 用途 |
|---|---|---|
| `gt.sortKey` | `"date"` | 排序字段 |
| `gt.sortAscending` | `false` | 排序方向 |
| `gt.gridMode` | `false` | 列表/网格切换 |

### 访问与沙箱相关

| 键 | 用途 | 存储方式 |
|---|---|---|
| `sandbox.accessRoute` | 逃逸通道选择：`auto` / `worseQuery` / `hotdog`。`AccessSetupView` 提供三项选择，`SandboxEscape.m` 直接读取同一键 | `@AppStorage` + `NSUserDefaults` |
| `GTContainerPath` | `SandboxEscape` 缓存的广铁通 2.0 容器路径，通过 worse_query 发现后持久化，下次启动优先尝试 | `NSUserDefaults stringForKey:/setObject:` |
| `WQHotdogCarrierBookmark.v1` | hotd0g 通道的 carrier bookmark 数据 | `Hotdog.m` `dataForKey:/setObject:` |
| `WQHotdogKeepExtensions` | 调试用：保留 hotd0g 扩展 | `boolForKey:` |
| `GTAccountScope` | 当前账户范围，`nil` 表示全部账户；`AppModel.accountScope` 初始化时恢复，变更时写入或 `removeObject` | `UserDefaults.standard.string/set/removeObject` |

### 位置模块相关（键前缀 `fakeLocation.`）

`BlinkModel`、`CellularDataSwitch`、`CoordinateEntryView` 使用 `fakeLocation.joystickSpeed`、`fakeLocation.cellularCycle`、`fakeLocation.routeTransmit`、`fakeLocation.cellularMode`、`fakeLocation.cellularOnboarded`、上次坐标、收藏坐标，以及 `inputCoordinateSystemWgs84`（坐标输入是否按 WGS-84）。数值键在读取时以 `> 0` 判断是否有有效存档，否则回退到代码内默认值。

### Cookie 持久化

`HCMClient` 使用 `HTTPCookieStorage.shared`，并在 init 时从 Application Support 下的 `hcm_cookies.json` 恢复 cookies；cookies 变更（`adopt`/`clearCookies`/请求后）调用 `persistCookies()` 原子写回该文件，使应用重启后无需重新登录即可恢复 HCM 会话。

## DEBUG 环境变量

仅在 `#if DEBUG` 下通过 `ProcessInfo.processInfo.environment` 读取，Release 构建中不生效：

| 变量 | 用途 | 使用位置 |
|---|---|---|
| `GT_DEMO_ROOT` | 覆盖容器根路径指向本地 Demo 目录，未设置时回退 `DemoContainer` Bundle 资源 | `AppModel.demoRoot()` |
| `GT_DEMO_SCREEN` | 启动后跳转指定页面：`browser`/`search`/`favorites`/`attachments`/`gallery`/`storage`/`accounts`/`settings`/`access`/`info`/`latestChat`/`latestChatImage`，以及 `hcm*` 系列与 `hcmWeb`、`blinkLocation` 等 Tab 路由 | `GTGoApp.applyDebugRouteIfNeeded()`、`AttendanceView.applyDebugRoute()` |
| `GT_DEMO_QUERY` | 预填充搜索关键词 | `SearchView.query` 初始化 |

## 硬编码常量

- **HCM 双域名**：`HCMClient.hosts` 为字典，`wx` → `https://wxd209e8d8d56cf2bf.hcmcloud.cn`，`railway` → `https://hcm.gzrailway.com.cn`；`loginURL`、`homeURL` 由当前 host 拼接为计算属性，`failoverHost()` 只在 auto 模式下切换
- **主题色板**：`Theme.swift` 中的静态颜色常量（accent、deepBlue、teal、indigo、amber、green、red、brown、purple）
- **IPA 命名**：`scripts/build_unsigned_ipa.sh` 通过 `xcodebuild -showBuildSettings` 读取版本号与构建号，输出 `GTGo-{beta|release}-{主.次.修订}-{构建号}.ipa`，当前为 `GTGo-beta-3.0-73.ipa`

## 架构特点与约束

- 无集中式配置管理类或配置加载层：各模块自行读取所需 UserDefaults 键，未通过依赖注入统一；功能开关与快捷菜单是唯一带独立枚举/存储封装的配置域
- Tab 装配由 `AppTab.isEnabled()` 条件渲染，设置 Tab（tag 4）始终存在；设置 Tab 的跨页跳转通过 `AppRouter.goToSettingsTab()` 置位 `navigateToSettingsTab`，再由 RootView 切换到 `settingsTabTag`
- 功能开关同时影响 Tab 可见性与快捷项可用性（`requiredTab` + `isDisabledByFeatureFlag()`），关闭的功能不会出现在 `apply()` 生成的快捷项中
- `gtgo://punch` 深链先切到人资 Tab（tag 2），延迟 0.3s 后发 `.hcmOpenPunchSheet` 通知，由 `HCMWebViewPage` 打开打卡抽屉
- 会话凭据不写入 Keychain：登录密码经 Security framework 的 RSA 公钥加密传输，cookies 落盘为 JSON
- DESIGN.md 第 8 节以清单项（发版检查表）形式约束版本号/构建号同步更新，代码中未做自动校验