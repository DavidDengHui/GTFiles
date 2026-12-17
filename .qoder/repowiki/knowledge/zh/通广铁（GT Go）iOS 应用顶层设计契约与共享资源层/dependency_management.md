## 1. 总体方式

仓库没有使用 SwiftPM、CocoaPods、Carthage、Go modules 或 npm 管理第三方依赖：未找到 `Package.swift` / `Package.resolved` / `Podfile` / `Cartfile` / `go.mod` / `package.json` / `*.podspec`，`GTGo.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/configuration` 为空目录，`project.pbxproj` 中也没有 `packageReferences` / `XCRemoteSwiftPackageReference` / `XCSwiftPackageProductDependency` 记录。

第三方代码采用两条并存路径：

1. **预编译二进制 vendoring**：`Vendor/idevice/` 中的 `idevice`（上游 Rust 项目，编译为 arm64 iOS 静态库 `libidevice_ffi.a`，经 C ABI + `module.modulemap` 暴露给 Swift）。这是仓库中唯一可见的预编译第三方二进制依赖。
2. **源码级移植（vendored source port）**：`GTGo/Sandbox/Hotdog.{h,m}`、`HotdogShim.h`（hotd0g，移植自 WQ Files，GPL-3.0-or-later）以 ObjC 源码形式直接位于应用 target 内；`GTGo/Features/Location/` 的位置 Tab 为 Blink（MIT）移植。

Apple 系统框架（MapKit、CoreLocation、WebKit 等）通过 Swift `import` 自动链接，主 target 的 `PBXFrameworksBuildPhase` 的 `files` 列表为空，未显式登记框架依赖。

## 2. Vendor/idevice：来源固定与版本策略

`Vendor/idevice/SOURCE.md` 把依赖来源、构建输入与产物哈希记录在一起，构成该依赖的可追溯基线：

- 上游：`https://github.com/jkcoxson/idevice.git`，提交固定为 `e98264c4194e6980173c576ac79a58adce95492b`。
- 补丁：`aurora-ios.patch`（C ABI 本地改动，范围包括可取消的配对接受、PIN/Bonjour/中继回调、配对文件序列化、受限的远程配对隧道与 RSD/DVT 位置操作、DVT set/clear 不等回复、借用式所有权、移除配对密钥日志等）。
- 解析锁定：`Cargo.lock`（version = 4，含 crates.io registry checksum；`LICENSES.txt` 头部记录的 Cargo.lock SHA-256 为 `735ead5f…f1131`）。
- 许可：上游 MIT 保留在 `LICENSE.idevice.txt`；`LICENSES.txt` 给出按目标与特性集选出的 174 个包清单（含 `cbindgen` 的 MPL-2.0 等非 MIT 条目）及原始许可/声明正文。
- 产物：`idevice.h`、`libidevice_ffi.a`、`module.modulemap` 均记录 SHA-256；记录中包含 2026-09-09 与 2026-09-17（新增同步 tunnel 阶段回调 ABI 后）两次重建哈希。

SOURCE.md 明确表述「源提交、锁文件和补丁是事实来源（source of truth），检入的头文件与静态库是由该组合产生的构建产物」；版本管理以「提交 + Cargo.lock + patch」为锚点，而非以二进制内容本身。

## 3. 构建目标与重建流程

SOURCE.md 记录的构建规格：`target: aarch64-apple-ios`、`profile: release`、`minimum deployment target: iOS 17.0`、`default features: disabled`、`features: ring,remote_pairing,tunnel_tcp_stack,dvt,location_simulation`；并说明 Aurora Location 自身为 iOS 18.0 部署目标，库的更低下限与该应用目标兼容。

重建流程（记录中的入口为 `scripts/build-idevice.sh`）包括：在忽略目录 `Vendor/idevice/.build/source` 检出具名提交、恢复固定锁文件、应用补丁、以 `--locked` 构建、校验期望 C 符号，并「成对替换」`libidevice_ffi.a` 与 `idevice.h`；同时重映射 Rust/C 源路径，使归档不泄露构建者本地用户/临时目录。`libidevice_ffi.a` 只包含 arm64 iOS 切片；记录中未承诺 Rust 归档可逐字节复现，而是以源/锁/补丁哈希确立可复现输入。

## 4. Xcode 侧集成约定

`GTGo.xcodeproj/project.pbxproj` 的主 target（Debug/Release 两套配置）通过构建设置接入 vendored 库：

- `HEADER_SEARCH_PATHS = $(PROJECT_DIR)/Vendor/idevice`
- `LIBRARY_SEARCH_PATHS[sdk=iphoneos*] = $(PROJECT_DIR)/Vendor/idevice`
- `OTHER_LDFLAGS[sdk=iphoneos*] = -lidevice_ffi -lc++ -lz -liconv -lresolv`
- `SWIFT_INCLUDE_PATHS = $(PROJECT_DIR)/Vendor/idevice`

链接与搜索路径均以 `sdk=iphoneos*` 条件限定，即真实设备构建链接该静态库；模拟器配置未声明对应库路径。`Vendor/idevice/module.modulemap` 将头文件声明为系统模块：`module idevice [system] { header "idevice.h" export * }`，Swift 代码直接 `import idevice`（`LocationEngine.swift`、`PairingService.swift`、`PairingStore.swift`）。

工程使用 `PBXFileSystemSynchronizedRootGroup`（`path = GTGo`）并通过 target 的 `fileSystemSynchronizedGroups` 挂载，因此新增的 Swift/ObjC 源文件（如 `ZipReader.swift`、`Hotdog.m`、`HotdogSupport.swift`）随目录自动纳入编译，不需要显式 `PBXBuildFile`/文件条目；`Vendor/idevice` 位于同步组之外，只经上述构建设置接入。`SWIFT_OBJC_BRIDGING_HEADER` 指向 `GTGo/Sandbox/GTGo-Bridging-Header.h`，该桥接头现同时 `#import "SandboxEscape.h"` 与 `#import "Hotdog.h"`，因此 ObjC 移植的 `wq_hotdog_*` 接口与沙箱逃逸接口都通过桥接头对 Swift 可见。

当前工程版本为 `MARKETING_VERSION = 2.9.0-beta.72`、`CURRENT_PROJECT_VERSION = 72`（`Config/Info.plist` 的 `CFBundleShortVersionString` / `CFBundleVersion` 分别引用这两个变量），`IPHONEOS_DEPLOYMENT_TARGET = 18.0`、`SWIFT_VERSION = 5.0`；`scripts/build_unsigned_ipa.sh` 从构建设置读取 MARKETING_VERSION / CURRENT_PROJECT_VERSION 并按 `GTGo-标记-版本号-构建号.ipa` 规则输出 `GTGo-beta-2.9.0-72.ipa`。

## 5. 源码移植依赖：hotd0g 与 Blink

**hotd0g（GPL-3.0-or-later）**：`GTGo/Sandbox/Hotdog.h`、`Hotdog.m`、`HotdogShim.h` 是从 WQ Files（`kolbicz/WQFiles`）移植的 hotd0g 备用沙箱通道，文件头注释标注原作者 Simon Münch（lostfnm）及 GPL-3.0-or-later。实现经 `com.apple.siri.VoiceShortcuts.xpc` 的 `-resolveBookmarkData:`，伪造 FileProvider 标识符换取 sandbox extension token；`HotdogShim.h` 注明 `wq_log`、`WQSiriClientBundleID`、`WQSiriIDLooksLikeSignulous` 等 shim 源自 WQ Files 的 `WQAccessSafety.h`。`Hotdog.m` 约 1700 行，含设备与 macOS/模拟器两套分支，模拟器分支将 `wq_hotdog_token` 等能力桩化为不可用（如返回 `-2`），注释说明仅用于回归测试 blob 代码。该通道由 `SandboxEscape.m` 的 `GTHotdogGrant` / `grantAccess` 包装调用。

**Blink（MIT）**：`THIRD_PARTY_NOTICES.md` 声明「位置」Tab 移植自 Blink（闪现）/ FakeLocation（`https://github.com/DavidDengHui/FakeLocation`，MIT），对应 `GTGo/Features/Location/` 下 `BlinkModel`、`BlinkTheme`、`BlinkGlass` 等命名。

**worse_query**：`THIRD_PARTY_NOTICES.md` 记录 `SandboxEscape.m` 的沙箱逃逸思路来自 forcequitOS 的 worse_query（未列出具体许可证）。

## 6. 许可与声明约定

`THIRD_PARTY_NOTICES.md` 是仓库级第三方组件登记表：按组件列出上游 URL、许可证与相关文件路径——idevice（MIT，指向 `Vendor/idevice/SOURCE.md`）、Blink（MIT）、hotd0g / WQ Files（GPL-3.0-or-later，列出 `Hotdog.h`、`Hotdog.m`、`HotdogShim.h`）、worse_query 思路来源。对 GPL 组件，该文件说明「该组件以 GPL-3.0-or-later 分发；GTGo 源码公开发布于 GitHub（含上述修改后的同源文件），满足 GPL 对源码可获得性的要求」，并给出完整 GPL-3.0 文本链接；仓库根目录未检入通用 `LICENSE` 文件（`LICENSE*` 仅存在于 `Vendor/idevice/`）。idevice 的 Rust 依赖许可则由 `Vendor/idevice/LICENSES.txt` 逐包汇总。

## 7. 运行期依赖路由

两条沙箱逃逸实现由偏好键 `sandbox.accessRoute` 选择（`GTGo/Features/Access/HotdogSupport.swift` 定义键与 `auto / worseQuery / hotdog` 取值）：`SandboxEscape.m` 在 `auto` 下先尝试 worse_query、不可用时回退 hotd0g，`worseQuery` 只走 worse_query，`hotdog` 优先 hotd0g；`route` 属性返回实际使用的 `worse_query` / `hotd0g` / `none`。切换偏好时 `HotdogSupport.setRoutePreference` 调用 `SandboxEscape.resetHotdog` 清空连接与载体缓存。hotd0g 需要一个由 `UIDocumentPicker` 选出的 FileProvider 载体文件夹（`HotdogCarrierPicker`），并暴露服务探测、身份问题与状态文案供 UI 呈现。

## 8. 依赖提供方文档化的接口契约

SOURCE.md 对 idevice 补丁暴露的 C ABI 给出调用约束：`aurora_pairable_host_accept` 的所有回调都在该函数返回前完成；回调字符串仅在回调期间借用，调用方必须复制；返回的错误与句柄需使用 `idevice.h` 中声明的对应释放函数；配对槽位为进程级单槽，并发配对会话需要未来的 session-handle ABI。`Hotdog.h` 同样声明 hotd0g 的契约：路径须为 `/private/var/...` 形式，句柄使用 `sandbox_extension_release` 释放（与 worse_query 句柄相同），并用 `-1..-5` 负码区分不支持、服务不可达、目标不可定位、无 token、token 无法消费等失败。上述为依赖提供方文档化的接口契约，而非本仓库代码强制校验。

## 9. 仓库卫生与记录差异

- 根 `.gitignore` 仅忽略 `.DS_Store`、`build/`、`DerivedData/`、`*.ipa`、`GITHUB_TOKEN.txt`、`*.token`；`Vendor/idevice/` 未被忽略，vendored 头文件、modulemap、`Cargo.lock`、补丁、许可与静态归档随仓库存在；hotd0g 源码随应用源码树检入。
- SOURCE.md 将 `Vendor/idevice/.build/source` 描述为「ignored」的临时检出目录，但根 `.gitignore` 未出现该路径条目，仓库中也未见 `.build` 目录。
- SOURCE.md 引用的重建入口为 `scripts/build-idevice.sh`，当前 `scripts/` 目录中只有 `build_unsigned_ipa.sh`（该打包脚本只做 `xcodebuild` + ad-hoc `codesign` + zip，不参与依赖获取）。
- hotd0g / Blink 没有类似 `SOURCE.md` 的独立来源与哈希记录，来源信息记录在 `THIRD_PARTY_NOTICES.md` 与文件头注释中。

## 10. 小结

该仓库的依赖管理是「零包管理器 + 二进制 vendoring + 源码移植」模式：idevice 的升级路径是更新上游提交、重新求解并锁定 `Cargo.lock`、调整 `aurora-ios.patch`、以固定特性集重建静态库，再同步更新头文件、产物哈希与许可清单；hotd0g / Blink 的升级与维护则体现为仓库内的源码移植文件与 `THIRD_PARTY_NOTICES.md` 中的来源/许可记录。日常构建完全依赖工程内已检入的 `Vendor/idevice` 产物、`-lidevice_ffi` 链接设置以及同步目录中的移植源码，因此不存在构建时下载依赖的步骤。