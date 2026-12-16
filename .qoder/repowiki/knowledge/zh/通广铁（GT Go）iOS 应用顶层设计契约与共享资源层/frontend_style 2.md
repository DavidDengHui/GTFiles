# GT Go 前端样式体系

本仓库为纯 SwiftUI 原生 iOS 应用，无任何 CSS/SCSS/Web 样式文件（已验证不存在 `*.css`、`*.scss`）。样式体系由三层构成：**DESIGN.md 设计契约（规范文档）→ GTGo/Design/ 设计令牌与共享组件 → Features/ 各视图按契约实现**。

## 1. 设计契约：DESIGN.md

仓库根目录的 `DESIGN.md`（《通广铁 · 设计规范》）是权威样式规范，明确声明用于"约束后续的界面与交互改动"，并附带提交前检查清单（第 9 节）。核心规则（均为文档明文规定）：

- **原生优先**：优先使用系统组件（`List`、`NavigationStack`、`TabView`、`Menu`、`alert`、`confirmationDialog`、`searchable`），不做过度自绘；不得自绘或改色导航栏，液态玻璃样式由系统 `TabView` 自带（iOS 26+）。
- **背景约束**：统一使用系统分组背景，禁止自定义渐变/粒子/循环动画背景；禁止 `repeatForever` 动画背景与全屏 `Material` 叠加；材质仅限一次性浮层（加载/复制提示），不得用于常驻列表或卡片。
- **玻璃效果约束**：液态玻璃仅由系统组件自带，不自建玻璃卡片；仅应用图标允许绘制液态玻璃质感。
- **图标**：一律使用 SF Symbols（代码验证：`systemName:` 在 14 个文件中出现 51 处，未见其他图标来源）。
- **字体层级**：正文与说明用 `.body` / `.caption` / `.caption2`；路径、版本等技术信息用等宽字体（`FileInfoView.swift:56` 中 `.font(.system(size: 13, design: .monospaced))` 印证）。
- **文案规范**：标题 2–6 字；每个入口最多一行辅助提示；错误提示只说原因与下一步。
- **性能规范**：滚动容器必须使用 `List` / `LazyVGrid`；列表行不嵌套大面积模糊、阴影、渐变叠层。
- **外观检查**：清单要求新页面在浅色/深色两种外观下逐页检查。

## 2. 设计令牌：GTGo/Design/Theme.swift

`enum Theme` 以静态 `Color` 常量集中定义 9 个语义色：`accent`（主色，sRGB 0.075/0.384/0.869 蓝）、`deepBlue`、`teal`、`indigo`、`amber`、`green`、`red`、`brown`、`purple`。同文件提供 `Color(hex: UInt32)` 扩展用于十六进制取色。DESIGN.md 第 5 节明文规定"主题色沿用 `Theme`：主色 accent，辅助色 teal / indigo / amber / green / red / brown / purple"。

令牌落地方式：
- **全局 tint**：`GTGoApp.swift` 在 `WindowGroup` 根部 `.tint(Theme.accent)`，使全应用控件继承主色。
- **Asset Catalog**：`Assets.xcassets/AccentColor.colorset` 与 `Theme.accent` 数值一致；`LaunchBackground.colorset` 定义浅色（近白蓝）与显式 dark 变体（深蓝黑）两套启动背景色，支持深色模式。
- **跨模块使用**：`Theme.*` 在 15 个文件出现 55 处，覆盖 Home、Storage、Attendance（HCM）、Search、Favorites 等全部业务线，如 `HomeView` 中按访问状态映射语义色（direct→green、searching→amber、unavailable→red）。

## 3. 共享组件层：GTGo/Design/Components.swift（450 行）

可复用样式组件集中于此：
- **`FileIcon` + `FileKind`**：按 UTType 统一映射文件类型的 SF Symbol 与着色（目录→accent、表格→green、压缩包→brown、源码→teal 等），图标以 `.foregroundStyle(tint.gradient)` 渲染。
- **`GlassCapsule` / `.glassCapsule(tint:)` ViewModifier**：iOS 26+ 用 `.glassEffect(.regular.tint(tint).interactive(), in: Capsule())`，旧系统回退为 `.ultraThinMaterial` 胶囊 + 主色 35% 叠色——对应 DESIGN.md 中"分享栏为带蓝色强调的液态玻璃胶囊"的规定。
- **`BusyOverlay`**：全局加载浮层，`.regularMaterial` 圆角 16 卡片 + 0.16s easeOut 过渡，是文档允许的"一次性浮层材质"实例。
- **`EmptyHint`**：统一空状态（tertiary 大图标 + secondary 标题 + footnote 说明）。
- **`SelectionToolbar`**：合并式选择工具栏（✕ 退出 + 选择/全选），注释说明 ✕ 槽位常驻占位以防按钮位移，实现 DESIGN.md 第 3 节的选择态交互契约。
- **`AccountScopeMenu`**：账户筛选 Menu，统一 SF Symbol + footnote semibold 样式。
- 另含 UIKit 桥接的拖拽圈选/边缘自动滚动基础设施（`ScrollProxy`、`EdgeScrollDriver` 等），服务于文件多选交互。

视图内局部组件延续同一风格，如 `HomeView` 的 `ActionRowLabel`：30×30 主题色渐变圆角图标底（`tint.gradient` + cornerRadius 8，无阴影），严格对应 DESIGN.md"圆角图标底可使用主题色渐变（30×30 以内），不加阴影"的规定；`FavoriteChip` 用 `Color(.tertiarySystemGroupedBackground)` 系统语义背景。

## 4. 布局与导航约定（已在代码验证）

- 根容器为原生双 Tab `TabView`（文件/考勤），各 Tab 内嵌 `NavigationStack`（`GTGoApp.swift`）。
- 分组列表统一 `.listStyle(.insetGrouped)`（HomeView、FavoritesView、StorageOverviewView），文件浏览器用 `.plain`。
- 页面用 `navigationTitle` 大标题，sheet 页 `.inline`；弹窗/分享/预览统一走根视图的 `.sheet` / `.alert` / `.fullScreenCover` / `.quickLookPreview` 集中挂载。
- 长按统一系统 `.contextMenu`；`.searchable`、`.alert`、`.confirmationDialog` 等系统交互修饰符在 14 个文件出现 35 处。

## 5. 响应式与深色模式策略

未见自定义断点/尺寸类系统；适配依赖 SwiftUI 原生布局与系统语义色（`.primary`/`.secondary`/`.tertiary`、`tertiarySystemGroupedBackground`）。深色模式通过系统语义色自动适配 + Asset Catalog 显式 dark 变体（LaunchBackground、AppIcon 按 DESIGN.md 提供显式 Dark 1024 图）实现；DESIGN.md 检查清单将双外观逐页检查列为提交前必查项。

## 6. 约定强度说明

上述"禁止/必须/不得"类规则均直接引自 DESIGN.md 明文（含提交前检查清单），属于文档化的项目约束，而非 lint/CI 自动强制；Theme 令牌与共享组件的跨模块一致使用是已验证的代码约定。