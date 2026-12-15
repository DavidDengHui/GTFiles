## 1. 总体方案

本项目采用 **Xcode 原生工程（`GTGo.xcodeproj`）+ 单个 Bash 打包脚本 + 预编译 Rust 静态库（`Vendor/idevice`）** 的构建体系，面向 TrollStore/越狱侧载分发场景产出未签名 IPA。仓库树中未见 Makefile、Dockerfile、Fastlane、SPM 依赖清单，也未见 CI 配置（无 `.github`、`.gitlab-ci*`、`Fastfile`、`Gemfile`、`Rakefile`）；构建、测试、打包均在本地通过 Xcode/xcodebuild 完成。

`README.md` 的构建段落给出的前置条件是 Xcode 27（iOS 27 SDK）或兼容的更高版本，并直接调用 `./scripts/build_unsigned_ipa.sh`。

## 2. Xcode 工程结构

- `project.pbxproj` 为 `objectVersion = 77` 的新式工程，源码目录使用 `PBXFileSystemSynchronizedRootGroup`（文件系统同步组，路径 `GTGo`），新增源文件无需手工登记到工程。
- 两个 target：主应用 `GTGo`（bundle id `com.ddh.GTGo`）与 UI 测试 `GTGoUITests`（`GTGoUITests/GTGoUITests.swift`）。
- 共享 scheme `GTGo.xcodeproj/xcshareddata/xcschemes/GTGo.xcscheme`：Test/Launch/Analyze 用 Debug 配置，Profile/Archive 用 Release；TestAction 引用 `GTGoUITests.xctest` 且 `parallelizable = "NO"`。
- 工程级（Debug/Release 一致）关键构建设置：`SWIFT_VERSION = 5.0`、`IPHONEOS_DEPLOYMENT_TARGET = 18.0`（由先前的 16.0 提升）、`SDKROOT = iphoneos`、`SWIFT_STRICT_CONCURRENCY = minimal`、`ENABLE_USER_SCRIPT_SANDBOXING = YES`；Release 走 `SWIFT_COMPILATION_MODE = wholemodule`、`-Osize`。
- 主 target 级设置：`TARGETED_DEVICE_FAMILY = "1,2"`、`SUPPORTS_MACCATALYST = NO`；Swift/ObjC 混编通过 `SWIFT_OBJC_BRIDGING_HEADER = GTGo/Sandbox/GTGo-Bridging-Header.h` 桥接沙箱逃逸 ObjC 代码。
- 配置外置于 `Config/`：`GENERATE_INFOPLIST_FILE = NO`，使用手写 `Config/Info.plist`（版本号经 `$(MARKETING_VERSION)` / `$(CURRENT_PROJECT_VERSION)` 变量注入）；`CODE_SIGN_ENTITLEMENTS = Config/GTGo.entitlements` 声明 App Group `group.com.ddh.GTGo`（沙箱逃逸共享容器依赖此 entitlement）。`Info.plist` 的 `UIRequiredDeviceCapabilities` 限定 `arm64`。
- `Info.plist` 同时承载与位置模拟相关的构建/运行声明：`NSLocationWhenInUseUsageDescription`、`NSLocationAlwaysAndWhenInUseUsageDescription`、`NSLocalNetworkUsageDescription`、`NSBonjourServices`（`_remotepairing-pairable-host._tcp`）、`UIBackgroundModes = [location]`、URL scheme `gtgo` 与 `blink`、`LSApplicationQueriesSchemes` 含 `localdevvpn`。

## 3. idevice C FFI 静态依赖的链接配置

主 target（Debug 与 Release 相同）新增：

- `HEADER_SEARCH_PATHS = "$(PROJECT_DIR)/Vendor/idevice"`；
- `SWIFT_INCLUDE_PATHS = "$(PROJECT_DIR)/Vendor/idevice"`（UI 测试 target 也设置此项，以便共享模块映射）；
- 仅限真机的链接设置：`"LIBRARY_SEARCH_PATHS[sdk=iphoneos*]" = "$(PROJECT_DIR)/Vendor/idevice"`、`"OTHER_LDFLAGS[sdk=iphoneos*]" = "-lidevice_ffi -lc++ -lz -liconv -lresolv"`（即静态库与系统库仅在 iphoneos 条件下参与链接，模拟器目标不受影响）。
- `Vendor/idevice/module.modulemap` 以 `module idevice [system]` 暴露 `idevice.h`，使 Swift 可导入该 C ABI。

依赖溯源记录在 `Vendor/idevice/SOURCE.md`：上游 `jkcoxson/idevice` 固定提交 `e98264c4194e6980173c576ac79a58adce95492b`，MIT 许可证保存在 `LICENSE.idevice.txt`，依赖许可清单在 `LICENSES.txt`，源码改动为 `aurora-ios.patch`，依赖解析固定于 `Cargo.lock`。该文档明确“源码提交、lock 文件与补丁是源真相（source of truth），检入的头文件与静态库是由此组合生成的构建产物”，并记录两次构建（Xcode 26.6 / iPhoneOS 26.5，及 Xcode 27.0 / iPhoneOS 27.0 增加同步 tunnel 阶段回调 ABI 的重建）的各产物 SHA-256、构建目标 `aarch64-apple-ios`、`--locked` 构建、特性集 `ring,remote_pairing,tunnel_tcp_stack,dvt,location_simulation`（默认特性关闭）、库最低部署目标 iOS 17.0，以及 `lipo`/`nm`/clang 链接冒烟测试的验证记录。

需要注意的当前状态差异：`SOURCE.md` 指示的构建脚本 `scripts/build-idevice.sh` 在 `scripts/` 中未见（该目录仅含 `build_unsigned_ipa.sh`），且当前 `Vendor/idevice/` 快照列出 `Cargo.lock`、两份许可证、`SOURCE.md`、`aurora-ios.patch`、`idevice.h`、`module.modulemap`，未见 `libidevice_ffi.a` 归档；而链接参数期望该归档位于 `Vendor/idevice`。

## 4. 未签名 IPA 打包流程（`scripts/build_unsigned_ipa.sh`）

脚本以 `set -euo pipefail` 严格模式运行，流程为：

1. **读取版本**：`xcodebuild -showBuildSettings` 提取 `MARKETING_VERSION` 与 `CURRENT_PROJECT_VERSION`；任一为空即报错退出（脚本强制校验）。
2. **推导命名**：按版本号是否含 `-beta.*` 后缀决定标记 `beta`/`release`，输出路径为 `build/GTGo-{标记}-{主.次.修订}-{构建号}.ipa`（与 DESIGN.md §8 命名规范一致，由脚本 case 分支实现）。
3. **构建**：清空 `build/DerivedData` 后，`xcodebuild -configuration Release -destination 'generic/platform=iOS'` 并显式传入 `CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO` 关闭签名；构建后校验 `GTGo.app` 产物存在，缺失即失败退出。
4. **ad-hoc 重签嵌入 entitlements**：`xattr -cr` 清理扩展属性后，`codesign -f -s - --entitlements Config/GTGo.entitlements` 对主二进制做 ad-hoc 签名。脚本注释说明意图：让侧载签名工具保留/注册 App Groups，否则沙箱逃逸拿不到 group。
5. **打包与校验**：复制到临时 `Payload/` 目录，`COPYFILE_DISABLE=1 /usr/bin/zip -qry -X` 生成 IPA（避免 macOS 元数据），`unzip -t` 做完整性校验，最后输出路径与 `shasum -a 256` 校验和。

## 5. 版本号与发布约定（DESIGN.md §8，文档明文规定）

- 版本格式为 `主.次.修订-beta.构建号`；文档规定：未明确指定为正式版时保留 `beta` 标记，且 `CFBundleShortVersionString` 与 `MARKETING_VERSION` 保持一致。
- 语义化递增规则（文档规定）：大范围重构/重磅独立新功能主版本 +1（次、修订归 0）；新增小功能次版本 +1（修订归 0）；仅修复优化修订号 +1；每次构建构建号 +1。
- 文档规定构建号（`CURRENT_PROJECT_VERSION` / `CFBundleVersion`）**只增不减、不随版本重置**；发版时同步更新工程内两个版本字段及 README 版本段落。
- 当前工程实际值：`MARKETING_VERSION = "2.8.1-beta.71"`、`CURRENT_PROJECT_VERSION = 71`，两者尾号同步。
- `ATTENDANCE_ANALYSIS.md` 维护逐版构建记录表，最新两行为 `2.8.0-beta.70`（移植 Blink 定位模拟为「位置」Tab、最低系统升至 iOS 18）与 `2.8.1-beta.71`（位置 Tab 启动白屏修复、配对引导时序修正）。
- 观测到的文档漂移：`README.md` 的“当前”版本段落仍为 `2.7.2-beta.56（Build 56）`，与工程实际 `2.8.1-beta.71` 不一致，即 DESIGN.md §8 的 README 同步要求目前处于人工维护状态。
- DESIGN.md §9 提交前检查清单包含“版本号与构建号是否按规范更新”一项（人工检查项，非自动化强制）。

## 6. 产物与仓库卫生

`.gitignore` 排除 `build/`、`DerivedData/`、`*.ipa` 以及 `GITHUB_TOKEN.txt`、`*.token` 等凭证文件——构建产物与密钥不入库；发布产物为脚本输出的本地 IPA 文件（附 SHA-256），未见自动上传/发布通道。`Vendor/idevice/.build/source` 按 SOURCE.md 描述为被忽略的一次性检出目录（可用 `IDEVICE_BUILD_DIR` 改路径），脚本会重置该目录并在构建时重映射源码路径，使归档不暴露构建者本地路径。

## 7. 约束与规则汇总

**实现强制**（脚本/pbxproj/plist 可验证）：版本号读取失败或产物缺失时打包中止；IPA 命名由脚本按 beta/release 分支生成；IPA 经 `unzip -t` 校验并输出 SHA-256；设备能力限定 arm64；App Group entitlement 在打包时经 ad-hoc 签名嵌入；`libidevice_ffi` 及系统依赖库仅在 `sdk=iphoneos*` 条件下链接。

**文档规定**（DESIGN.md §8、Vendor/idevice/SOURCE.md）：构建号只增不减；未指定正式版时保持 beta 标记；发版同步更新工程版本字段与 README；idevice 依赖以固定提交 + `Cargo.lock` + `aurora-ios.patch` 为可复现输入、头文件与静态库为生成的产物。这些依赖人工遵守，仓库内未见 CI 或钩子自动校验。