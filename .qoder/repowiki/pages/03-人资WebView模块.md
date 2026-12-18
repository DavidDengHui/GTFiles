# 人资 WebView 模块

> 文件: `GTGo/Features/Attendance/HCMWebViewPage.swift` · `WeChatJSBridge.swift`

## 定位

人资 Tab 是一个可见 WKWebView 主页（`https://wxd209e8d8d56cf2bf.hcmcloud.cn/hcm/v/`），用于查看与操作官方页面；打卡等操作不再走应用内抽屉或原生接口，统一经右上角按钮以广铁通深链直达。

## 页面结构（HCMWebViewPage）

- `HCMWebViewHost`：可见 WKWebView，`uaMode` 由 `hcm.webUA` 决定（`wechat` 默认 / `browser`），加载 `/hcm/v/`。
- 上下全屏延伸（`.ignoresSafeArea(.container, edges: [.top, .bottom])`），配合 topFix / bottomFix 动态避让；底栏固定到 App 标签栏上方，背景透出。
- `statusBarTapArea`：状态栏区域透明点击层，点击回顶（`.hcmWebScrollTop`）。
- `pullHeader`：顶部下拉交互。下拉跟随手指出现「快捷人资」胶囊（松手钉住 4 秒，点击调 `EmobileDeepLinks.openSaved()`）；下拉超过 110pt 变「松手刷新」，松手才 reload，回拉到阈值内松手不触发。旧的随滚动显隐悬浮按钮与逻辑已删除。
- 加载指示与错误提示浮层；未登录探测（guest）后弹出「登录广铁集团人力资源」选择浮层（验证码 / 账号密码 / 重置密码 + 取消）。浮层点击空白不关闭，只能经「取消」或选择方式离开，关闭后可由「登录」按钮重新唤起。
- 登录入口使用官方格式 `/hcm/login?app_type=pre_emp_enter&mode=GETCODE|PWD&next=…`；「重置密码」走 GETCODE 并携带 reset 标记，页面载入完成后自动点击 `.password-forgotten`。游客态登录方式选择使用原生 alert（验证码 / 账号密码 / 重置密码 / 取消）；顶部下拉胶囊与登录按钮使用系统玻璃按钮样式，加载/错误提示使用系统玻璃面板。

## 注入脚本（WeChatJSBridge）

- 模拟微信 `WeixinJSBridge`：`getLocation` / `geoLocation` 立即回坐标（取「位置」页选中模拟点或默认广州铁路集团），`navigator.geolocation` 同样包装固定坐标。
- `bottomFix`：`.el-footer` 设为 `display:contents`；通用抬升 fixed/sticky/absolute 贴底元素（含 `.bottom-menu` 首页/我的、底部按钮栏、分页栏、回顶悬浮按钮、页内 absolute 操作栏）到 `window.__gtgoTabInset` 上方；sticky/absolute 元素按「自然位置超出标签栏的差值」只抬升重叠部分，避免底栏悬空过多留白；全屏弹窗/表单弹窗底部收缩到标签栏上方；滚动留白按「刚好越过页内底栏 + App 标签栏」的可见遮挡高度计算（嵌套滚动区只在底部延伸进遮挡区时补足，避免重复留白）；工作流操作栏滚动容器留白与页内底栏高度联动；每 1s 与 hashchange 后多时间点（覆盖异步数据加载）重新应用。
- `pullDetectJS`：仅在触摸链处于顶端时检测下拉（scrollTop 容差 6px），touchmove 上报 `gtPull {pull: 距离}`、touchend 上报 `{pullEnd: 松手距离}`，由原生按阈值判定刷新或钉住「快捷人资」。
- `watermarkRemovalJS`：水印清除——隐藏 `watermark`/`shuiyin`/`mask_div` 命名元素与「fixed/absolute + pointer-events:none + data:image 平铺背景 / 低透明度旋转覆盖层 / canvas」判据命中的覆盖层，MutationObserver + 2s 巡检防重建。
- `topFixJS`：每次应用动态比较搜索框/输入框与普通文字的可见 top（并纳入顶部标签上的小型绝对定位数字徽标/角标，避免角标探入状态栏），按「顶部内容刚好落到状态栏下方」补 `padding-top`（不缓存易受骨架/异步布局影响的基准）；`.top-background` 强制 `top:0` 保持贴屏幕最顶端；若 `el-main` 内已有可见 `.plugin-scroll-content` 只作用于最内层根并清理外层残留留白；旧版 Angular 全屏 fixed/absolute 壳（`.ui-view`）、全屏 `.el-dialog`/`.el-drawer` 等加顶部内边距避开状态栏；`hc-dialog-notify` 网络错误/提示浮层通过 `.content` 的顶部 margin 下移到状态栏下方（保持水平居中）；固定/吸顶顶栏下移；检测到窗口或任一可见滚动容器 `scrollTop>1` 时冻结顶部内容/顶栏/兜底留白计算（避免滚动过程中反复累加 `padding-top`），仅在页面位于顶部或加载阶段下移顶部元素；每 1s 与 hashchange 后多时间点（覆盖异步数据加载）应用。
- 下拉刷新：touchstart 记录控件链均在顶，touchmove 下拉开合后发 `refresh`，原生 2s 去抖后 reload（复用加载浮层）。
- 回顶：`window.__gtgoScrollTop`（窗口 + 页面内滚动容器平滑回顶）。

## 调试审计（DEBUG）

- `HCMWebViewHost` 注册 `gtDebug` message handler（仅 DEBUG），将页面 JS 回传的布局审计 JSON 追加写入应用 Documents/gt_debug.log；配合 `GT_HCM_EVAL_FILE` 对 HR 全量页面做自动化点击与几何断言。

## 深链跳转

- 形态：`<scheme>://WidgetExtension?<web路径>`（来自广铁通小组件实现）。
- scheme 优先 `com.weaver.emobile10`，回退 `emobile10`，均经 `canOpenURL` 探测。
- 跳转方式（`punch.mode`）：
  - `deeplink`（默认）：按 `punch.path` 直达，缺省 `/mobile/uk/application`（工作台），空值同样回退工作台。
  - `shortcut`：运行指定名称快捷指令（`punch.shortcutName`，广铁通 WVAttendanceIntent）。
  - `app`：仅打开广铁通。
- 全部预设路由见 `EmobileDeepLinks.items`（约 60 条 `/mobile/*`），设置页支持自定义路径输入。

## 设置（AttendanceSettingsView）

- 网页标识：微信内置（默认，页面为微信环境设计、更稳定）/ 兼容浏览器，切换后发 `.hcmWebReload`。
- 跳转方式：深链直达（推荐）/ 快捷指令 / 仅打开广铁通。
- 跳转目标：`DeepLinkTargetPicker`，支持自定义路径 + 预设页面列表。
- 清除网页数据：`WKWebsiteDataStore` 全类型清除，需重新登录。

## 默认状态

人资 Tab 默认不启用（`AppTab.defaultEnabled`），需在设置 → 功能中开启。