# 人资 WebView 模块

> 文件: `GTGo/Features/Attendance/HCMWebViewPage.swift` · `WeChatJSBridge.swift`

## 定位

人资 Tab 是一个可见 WKWebView 主页（`https://wxd209e8d8d56cf2bf.hcmcloud.cn/hcm/v/`），用于查看与操作官方页面；打卡等操作不再走应用内抽屉或原生接口，统一经右上角按钮以广铁通深链直达。

## 页面结构（HCMWebViewPage）

- `HCMWebViewHost`：可见 WKWebView，`uaMode` 由 `hcm.webUA` 决定（`wechat` 默认 / `browser`），加载 `/hcm/v/`。
- 底部延伸至导航栏之下（`ignoresSafeArea(.container, edges: .bottom)`），配合 bottomFix 留白。
- `statusBarTapArea`：状态栏区域透明点击层，点击回顶（`.hcmWebScrollTop`）。
- `floatingBar`：右上悬浮按钮「快捷跳转」（`checkmark.seal`），调用 `EmobileDeepLinks.openSaved()`；滚动时自动隐藏（scrollGuardJS 上报 `gtScroll`）。
- 加载指示与错误提示浮层；未登录探测（guest）后弹出「登录广铁集团人力资源」选择浮层（验证码 / 账号密码 / 重置密码 / 在网页中登录）。
- 登录入口使用官方格式 `/hcm/login?app_type=pre_emp_enter&mode=GETCODE|PWD&next=…`。

## 注入脚本（WeChatJSBridge）

- 模拟微信 `WeixinJSBridge`：`getLocation` / `geoLocation` 立即回坐标（取「位置」页选中模拟点或默认广州铁路集团），`navigator.geolocation` 同样包装固定坐标。
- `bottomFix` v2：按偏移 + 导航高度 + 间隙计算目标留白，写入视口滚动容器与页面内滚动区 `paddingBottom`，避免浮动选项卡遮挡内容。
- `scrollGuardJS`：捕获滚动方向与轻点（tap）上报 `gtScroll` / `tap`，驱动悬浮按钮自动隐藏与恢复。
- 下拉刷新：touchstart 记录控件链均在顶，touchmove 下拉开合后发 `refresh`，原生 2s 去抖后 reload（复用加载浮层）。
- 回顶：`window.__gtgoScrollTop`（窗口 + 页面内滚动容器平滑回顶）。

## 深链跳转

- 形态：`<scheme>://WidgetExtension?<web路径>`（来自广铁通小组件实现）。
- scheme 优先 `com.weaver.emobile10`，回退 `emobile10`，均经 `canOpenURL` 探测。
- 跳转方式（`punch.mode`）：
  - `deeplink`（默认）：按 `punch.path` 直达，缺省 `/mobile/uk/application`（工作台），空值同样回退工作台。
  - `shortcut`：运行指定名称快捷指令（`punch.shortcutName`，广铁通 WVAttendanceIntent）。
  - `app`：仅打开广铁通。
- 全部预设路由见 `EmobileDeepLinks.items`（约 60 条 `/mobile/*`），设置页支持自定义路径输入。

## 设置（AttendanceSettingsView）

- 网页标识：兼容浏览器（推荐）/ 微信内置，切换后发 `.hcmWebReload`。
- 跳转方式：深链直达（推荐）/ 快捷指令 / 仅打开广铁通。
- 跳转目标：`DeepLinkTargetPicker`，支持自定义路径 + 预设页面列表。
- 清除网页数据：`WKWebsiteDataStore` 全类型清除，需重新登录。

## 默认状态

人资 Tab 默认不启用（`AppTab.defaultEnabled`），需在设置 → 功能中开启。