## 1. 总体方案

本项目采用 **Xcode 原生工程（`GTGo.xcodeproj`）+ 单个 Bash 打包脚本（`scripts/build_unsigned_ipa.sh`）+ 预编译 Rust 静态库（`Vendor/idevice`）+ 仓库根 `appcast.json` 发布清单** 的构建体系，面向 TrollStore/越狱与 SideStore/AltStore 侧载分发场景产出未签名 IPA。仓库树中未见 Makefile、Dockerfile、Fastlane、SPM 依赖清单，也未见 CI 配置（无 `.github`、`.gitlab-ci*`、`Fastfile`、`Gemfile`、`Rakefile`）；构建、测试、打包均在本地通过 Xcode/xcodebuild 完成，产物经 GitHub Releases 托管、由应用内更新服务读取 `appcast.json` 比较构建号。

`README.md`「构建未签名 IPA」段落给出的前置条件是 Xcode 27（iOS 27 SDK）或兼容的更高版本，并直接调用 `./scripts/build_unsigned_ipa.sh`。

## 2. Xcode 工程结构

- `project.pbxproj` 为 `objectVersion = 77` 的新式工程，源码目录使用 `PBXFileSystemSynchronizedRootGroup`（文件系统同步组，路径 `GTGo`），新增源文件无需手工登记到工程。
- 两个 target：主应用 `GTGo`（`PRODUCT_BUNDLE_IDENTIFIER = com.ddh.GTGo`）与 UI 测试 `GTGoUITests`（`com.ddh.GTGoUITests`，源码 `GTGoUITests/GTGoUITests.swift`，`GENERATE_INFOPLIST_FILE = YES`）。
- 共享 scheme `GTGo.xcodeproj/xcshareddata/xcschemes/GTGo.xcscheme`：Test/Launch/Analyze 用 Debug 配置，Profile/Archive 用 Release；TestAction 引用 `GTGoUITests.xctest` 且 `parallelizable = "NO"`。
- 工程级（Debug/Release 一致）关键构建设置：`SWIFT_VERSION = 5.0`、`IPHONEOS_DEPLOYMENT_TARGET = 18.0`、`SDKROOT = iphoneos`、`SWIFT_STRICT_CONCURRENCY = minimal`、`ENABLE_USER_SCRIPT_SANDBOXING = YES`；Debug 为 `GCC_OPTIMIZATION_LEVEL = 0` / `SWIFT_OPTIMIZATION_LEVEL = -Onone`，Release 为 `SWIFT_COMPILATION_MODE = wholemodule` / `-Osize`。
- 主 target 级设置：`TARGETED_DEVICE_FAMILY = "1,2"`、`SUPPORTS_MACCATALYST = NO`；Swift/ObjC 混编通过 `SWIFT_OBJC_BRIDGING_HEADER = GTGo/Sandbox/GTGo-Bridging-Header.h` 桥接沙箱逃逸 ObjC 代码。
- 配置外置于 `Config/`：`GENERATE_INFOPLIST_FILE = NO` + `INFOPLIST_FILE = Config/Info.plist`，版本号经 `$(MARKETING_VERSION)` / `$(CURRENT_PROJECT_VERSION)` 变量注入；`CODE_SIGN_ENTITLEMENTS = Config/GTGo.entitlements`，其中仅声明 App Group `group.com.ddh.GTGo`（沙箱逃逸共享容器依赖此 entitlement）。
- `Info.plist` 同时承载与位置模拟、侧载运行相关的声明：`UIRequiredDeviceCapabilities = [arm64]`、`NSLocationWhenInUseUsageDescription`、`NSLocationAlwaysAndWhenInUseUsageDescription`、`NSLocalNetworkUsageDescription`、`NSBonjourServices`（`_remotepairing-pairable-host._tcp`）、`UIBackgroundModes = [location]`、`ITSAppUsesNonExemptEncryption = false`、`LSSupportsOpeningDocumentsInPlace`、URL scheme `gtgo` 与 `blink`、显示名 `通广铁`。
- 当前 `NSAppTransportSecurity` 为 `NSAllowsArbitraryLoads = true`（放开明文/自签 HTTPS 加载，供人资 WebView 与内网页面使用）；`LSApplicationQueriesSchemes` 现为 `localdevvpn`、`livecontainer`、`sidestore`、`altstore`、`emobile10`、`com.weaver.emobile10`、`shortcuts`——人资页改为经深链唤起官方广铁通后，白名单以 emobile 系列 scheme 与 shortcuts 为主，文件中已不含 `weixin`。

## 3. idevice C FFI 静态依赖的链接配置

主 target（Debug 与 Release 相同）：

- `HEADER_SEARCH_PATHS = "$(PROJECT_DIR)/Vendor/idevice"`；
- `SWIFT_INCLUDE_PATHS = "$(PROJECT_DIR)/Vendor/idevice"`（UI 测试 target 也设置此项，以便共享模块映射）；
- 仅限真机的链接设置：`"LIBRARY_SEARCH_PATHS[sdk=iphoneos*]" = "$(PROJECT_DIR)/Vendor/idevice"`、`"OTHER_LDFLAGS[sdk=iphoneos*]" = "-lidevice_ffi -lc++ -lz -liconv -lresolv"`（静态库与系统库仅在 iphoneos 条件下参与链接，模拟器目标不受影响）。
- `Vendor/idevice/module.modulemap` 以 `module idevice [system]` 暴露 `idevice.h`，使 Swift 可导入该 C ABI。

依赖溯源记录在 `Vendor/idevice/SOURCE.md`：上游 `jkcoxson/idevice` 固定提交 `e98264c4194e6980173c576ac79a58adce95492b`，MIT 许可证保存在 `LICENSE.idevice.txt`，依赖许可清单在 `LICENSES.txt`，源码改动为 `aurora-ios.patch`，依赖解析固定于 `Cargo.lock`。该文档明确“源码提交、lock 文件与补丁是源真相（source of truth），检入的头文件与静态库是由此组合生成的构建产物”，并记录两次构建（Xcode 26.6 / iPhoneOS 26.5，及 Xcode 27.0 / iPhoneOS 27.0 增加同步 tunnel 阶段回调 ABI 的重建）的各产物 SHA-256、构建目标 `aarch64-apple-ios`、`--locked` 构建、特性集 `ring,remote_pairing,tunnel_tcp_stack,dvt,location_simulation`（默认特性关闭）、库最低部署目标 iOS 17.0，以及 `lipo`/`nm`/clang 链接冒烟测试的验证记录。

当前状态差异（与上一版卡片一致）：`SOURCE.md` 指示的构建脚本 `scripts/build-idevice.sh` 在 `scripts/` 中未见（该目录仅含 `build_unsigned_ipa.sh`），且 `Vendor/idevice/` 快照仅列出 `Cargo.lock`、两份许可证、`SOURCE.md`、`aurora-ios.patch`、`idevice.h`、`module.modulemap`，未见 `libidevice_ffi.a` 归档；而链接参数期望该归档位于 `Vendor/idevice`。

## 4. 未签名 IPA 打包流程（`scripts/build_unsigned_ipa.sh`）

脚本以 `set -euo pipefail` 严格模式运行，从脚本所在目录上溯定位仓库根，流程为：

1. **幽灵文件预清理**：`find GTGo -name "* 2.swift" -delete` 与 `rm -f "appcast 2.json"`。脚本注释说明原因：知识库同步偶发产生「 2」重复源文件，同名类型重复定义会毁掉构建。`.gitignore` 亦排除 `* 2.swift|json|md|yaml` 与 `* ?.swift|json|md|yaml` 等同步产物。
2. **读取版本**：`xcodebuild -showBuildSettings` 提取 `MARKETING_VERSION` 与 `CURRENT_PROJECT_VERSION`；任一为空即报错退出（脚本强制校验）。
3. **推导命名**：按版本号是否含 `-beta.*` 后缀决定标记 `beta`/`release`，输出路径 `build/GTGo-{标记}-{主.次.修订}-{构建号}.ipa`（与 DESIGN.md §8 命名规范一致，由脚本 case 分支实现；当前实际产出 `GTGo-beta-4.4.0-110.ipa`，与 `appcast.json` 的下载 URL 文件名一致）。
4. **构建**：清空 `build/DerivedData` 后，`xcodebuild -configuration Release -destination 'generic/platform=iOS' -derivedDataPath build/DerivedData` 并显式传入 `CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO` 关闭签名；构建后校验 `GTGo.app` 产物存在，缺失即失败退出。
5. **在暂存副本上 ad-hoc 重签**：`mktemp -d` 建暂存目录，`cp -R` 产物到 `Payload/`，`xattr -cr` 清理扩展属性后 `codesign -f -s - --entitlements Config/GTGo.entitlements` 对主二进制签名。脚本注释说明两处意图：新版 macOS 会给 DerivedData 内可执行文件附着 `com.apple.provenance` 等来源追踪属性导致 codesign 直接拒绝，故在暂存副本上清属性再签名；嵌入 entitlements 是为了让侧载签名工具保留/注册 App Groups，否则沙箱逃逸拿不到 group。
6. **打包与校验**：在暂存目录内 `COPYFILE_DISABLE=1 /usr/bin/zip -qry -X` 生成 IPA（避免 macOS 元数据），删除暂存目录，`unzip -t` 做完整性校验，最后输出路径与 `shasum -a 256` 校验和。

## 5. 版本号、发布清单与发布约定

- DESIGN.md §8（文档明文规定）：版本格式 `主版本.次版本.修订号-beta.构建号`；未明确指定为正式版时保留 `-beta.构建号` 标记，`CFBundleShortVersionString` 与 `MARKETING_VERSION` 一致；语义化递增——大范围重构/重磅独立新功能主版本 +1（次、修订归 0），新增小功能次版本 +1（修订归 0），纯界面完善与修复修订号 +1，每次构建构建号 +1；构建号（`CURRENT_PROJECT_VERSION` / `CFBundleVersion`）只增不减、不随版本重置；发版同步更新工程内两个版本字段与 README 版本段落；IPA 命名统一为 `GTGo-标记-版本号-构建号.ipa`。
- 当前三处版本值一致：`project.pbxproj` 中 `MARKETING_VERSION = "4.4.0-beta.110"`、`CURRENT_PROJECT_VERSION = 110`；`README.md`「版本」段落为“当前：4.4.0-beta.110（Build 110）”；`appcast.json` 为 `{"version": "4.4.0-beta.110", "build": 109, "url": "https://github.com/DavidDengHui/GTGo/releases/download/v4.4.0-beta.110/GTGo-beta-4.4.0-110.ipa", "note": ...}`。上一版卡片记录的 README 版本漂移（2.7.2-beta.56）已消除。
- `appcast.json` 是应用内更新清单：`GTGo/Services/AppUpdateService.swift` 从 `https://raw.githubusercontent.com/DavidDengHui/GTGo/main/appcast.json`（含 gh-proxy 反代回退）拉取，以 `appcast.build > currentBuild` 判定有可用更新并展示 `note`。DESIGN.md §8 的发版同步清单未列出 `appcast.json`，实际发版需同时改动这三处（观测到的一致性，非文档规定）。
- `ATTENDANCE_ANALYSIS.md` 维护逐版构建记录表（版本 / 构建号 / 日期 / 变更），已补至 `4.4.0-beta.110`（2026-12-17，沙箱访问完全迁移 hotd0g、访问设置移除通道路由、深链默认工作台并支持自定义路径）；其 `4.2.0-beta.106` 行记录删除自建隧道整套与 HCM 原生服务层（约 -5000 行），人资页仅保留 WebView 主页 + 深链按钮——这些删除未改变工程/链接配置，仅在 `Info.plist` 的 ATS 与 scheme 白名单上留下痕迹。
- DESIGN.md §9 提交前检查清单包含“版本号与构建号是否按规范更新”一项（人工检查项，非自动化强制）。

## 6. 产物、发布通道与仓库卫生

`.gitignore` 排除 `build/`、`DerivedData/`、`*.ipa` 以及 `GITHUB_TOKEN.txt`、`*.token` 等凭证文件；另排除知识库同步幽灵文件，以及标注“4.0 自建隧道（私有，不入库）”的 `Vendor/sangfor/` 与 `GTGo/Services/Tunnel/TunnelLocalDefaults.swift`。发布产物为脚本输出的本地 IPA（附 SHA-256），分发地址形如 GitHub Releases 的 `v{version}` tag；仓库内未见上传脚本或 CI 流水线，发布与 `appcast.json` 更新为本地人工操作。`Vendor/idevice/.build/source` 按 SOURCE.md 描述为被忽略的一次性检出目录（可用 `IDEVICE_BUILD_DIR` 改路径），构建时重置并重映射源码路径，使归档不暴露构建者本地路径。

## 7. 约束与规则汇总

**实现强制**（脚本/pbxproj/plist 可验证）：打包前删除「 2」幽灵源文件与 `appcast 2.json`；版本号读取失败或 `GTGo.app` 缺失时中止；IPA 命名由脚本按 beta/release 分支生成；签名在 `mktemp -d` 暂存副本上执行（先 `xattr -cr` 清 `com.apple.provenance` 类属性）并嵌入 App Group entitlements；IPA 经 `unzip -t` 校验并输出 SHA-256；设备能力限定 arm64；`libidevice_ffi` 及系统依赖库仅在 `sdk=iphoneos*` 条件下链接；构建显式关闭代码签名。

**文档规定**（DESIGN.md §8/§9、`Vendor/idevice/SOURCE.md`、`README.md`）：构建号只增不减；未指定正式版时保持 beta 标记；发版同步更新工程两个版本字段与 README 版本段落；IPA 命名规范；idevice 依赖以固定提交 + `Cargo.lock` + `aurora-ios.patch` 为可复现输入、头文件与静态库为生成的产物；构建需 Xcode 27（iOS 27 SDK）或更高。这些依赖人工遵守，仓库内未见 CI 或钩子自动校验；`appcast.json` 的版本/构建号同步未写入 DESIGN.md §8。