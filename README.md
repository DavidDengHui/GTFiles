# GT Files · 广铁通助手

广铁通 2.0 的 iOS 文件快捷助手：一键分享最新聊天/流程附件，搜索、浏览与收藏应用文件，并支持桌面长按快捷项与快捷指令。

- Bundle ID：`com.ddh.GTFiles`
- 最低系统：iOS 16.0（iPhone / iPad 通用）
- 外观：iOS 26/27 使用系统液态玻璃，旧版本自动回退为材质效果
- 分发：未签名 IPA，通过 SideStore / AltStore 等工具签名安装；兼容 TrollStore 环境

## 功能

1. **最新聊天文件**：在 `Documents/Resource` 中定位最新的数字 ID 聊天文件夹（自动排除 IP 命名与系统目录），单文件直接弹出系统分享，多文件弹出选择面板。
2. **最新流程文件**：定位 `Documents/Resource` 根目录中修改时间最新的文件并直接分享。
3. **最新图片**：在应用数据目录（含各聊天文件夹）中定位修改时间最新的图片，直接应用内预览。
4. **所有图库**：网格展示应用数据目录中的全部图片，最新在前，缩略图标注来源（会话 ID 或目录名）；轻点预览，长按分享、收藏、简介。
5. **所有附件**：列出 `Documents/Resource` 根目录中的全部流程与邮件附件（修改时间新在前），轻点选择一个或多个文件后一键分享；长按可预览、分享、收藏或查看简介。
6. **搜索应用文件**：递归搜索 `Documents/Resource` 及其子目录，结果可预览、分享、收藏、查看简介、复制路径。
7. **浏览应用目录**：标准文件浏览器，支持列表/网格、名称/时间/大小/种类排序与升降序、文件夹内搜索、下拉刷新、新建文件夹、重命名、删除、简介（路径/种类/大小/时间/所有者/权限/Inode/项目数）。
8. **我的收藏**：主界面展示收藏卡片，点击预览或进入目录，长按分享；文件夹分享时自动打包为 UTF-8 ZIP。
9. **快捷操作**：桌面长按 4 个快捷项；App Intents 提供「最新聊天文件 / 最新流程文件 / 浏览目录 / 搜索应用文件 / 我的收藏」，可用于快捷指令与 Siri。

## 文件访问方式

GT Files 使用 **worse_query** 沙箱逃逸技术（无需越狱）直接读取广铁通 2.0 的数据容器（`com.weaver.emobile10`）。

- **直达访问**：TrollStore / 越狱环境下自动定位广铁通 2.0 的完整数据容器，无需额外授权。
- **沙箱逃逸**：普通设备利用 App Group 符号链接 + `containermanagerd` 机制，自动获取广铁通 2.0 容器的读写权限，启动即可用，无需手动授权。
- 分享与预览前会将文件复制到应用缓存，避免跨作用域读取失败；文件夹分享自动压缩。

> 签名要求：SideStore / AltStore 签名的 IPA 需保留 App Group (`group.com.ddh.GTFiles`) 授权。删除、重命名等修改会直接作用于广铁通 2.0 的原始文件，请谨慎操作。所有数据仅在本机处理，不上传服务器。

## 构建未签名 IPA

需要 Xcode 27（iOS 27 SDK）或兼容的更高版本：

```bash
./scripts/build_unsigned_ipa.sh
```

产物位于 `build/GTFiles-<版本>-<构建号>.ipa`，版本号读取自工程构建设置。构建使用 `Release` / `iphoneos` 并显式关闭代码签名，打包后校验 zip 完整性并输出 SHA-256。

## 技术参考

- worse_query 沙箱逃逸：[forcequitOS/worse_query](https://github.com/forcequitOS/worse_query)
- WQ Files 文件管理器：[kolbicz/WQFiles](https://github.com/kolbicz/WQFiles)

## 版本

当前：1.0.0-beta.5（Build 5）。大功能升级第二位，修复升第三位，构建号连续递增。