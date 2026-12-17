# App Intents 与快捷指令

> 文件: `GTGo/Intents/GTIntents.swift`

## 概述

通过 App Intents (iOS 16+) 提供 Siri 和快捷指令集成，同时支持桌面长按快捷项 (UIApplicationShortcutItem) 和 gtgo:// URL Scheme。

## App Intents

### LatestChatFileIntent
```
标题: 最新聊天文件
操作: 定位并分享广铁通中最新的聊天文件
```

### LatestProcessFileIntent
```
标题: 最新流程附件
操作: 定位并分享广铁通中最新的流程/邮件附件
```

### LatestChatImageIntent
```
标题: 最新聊天图片
操作: 定位并预览广铁通中最新的聊天图片
```

### PreviewLatestMediaIntent
```
标题: 查看最新图片媒体
操作: 在整个相册（图片与视频）中定位最新媒体并预览
```

### BrowseDirectoryIntent
```
标题: 浏览文件
操作: 打开广铁通文件浏览器
参数: direcotry (可选, 起始目录)
```

### SearchFilesIntent
```
标题: 搜索文件
操作: 在广铁通中搜索文件
参数: keyword (搜索关键词)
```

### FavoritesIntent
```
标题: 我的收藏
操作: 打开收藏文件列表
```

### StartLocationSimulationIntent
```
标题: 位置模拟（经纬度）
参数: latitude, longitude, name(可选)
操作: 打开 App 并立即开始位置模拟
```

## UIApplicationShortcutItem (桌面长按)

快捷项由设置中的「快捷菜单」自定义（`ShortcutMenuStore`，`gt.shortcutMenu`），默认包含 最新聊天文件 / 最新流程附件 / 最新图片媒体 / 位置模拟；排序与删除在设置页完成，与功能 Tab 开关联动。

## URL Scheme

```
gtgo://latestChat      → 文件 Tab, shareLatestChat
gtgo://latestProcess   → 文件 Tab, shareLatestProcess
gtgo://latestChatImage → 文件 Tab, previewLatestChatImage
gtgo://search          → 文件 Tab, router.path = [.search]
gtgo://favorites       → 文件 Tab, router.path = [.favorites]
gtgo://browse          → 文件 Tab, openBrowse()
gtgo://attendance|web  → 人资 Tab
gtgo://location|cellular → 位置 Tab
gtgo://settings|access|storage|gallery|accounts|info → 对应页面
```

## Payloads.swift

```swift
struct SharePayload: Identifiable {
    let id = UUID()
    let urls: [URL]
}

struct ChatSelectionPayload: Identifiable {
    let id = UUID()
    let folder: URL
    let files: [FileEntry]
}

struct InfoPayload: Identifiable {
    let id = UUID()
    let info: FileInfo
}

struct PreviewImagePayload: Identifiable {
    let id = UUID()
    let url: URL
    let entry: FileEntry
}

struct AlertPayload: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    let actionTitle: String?
    let action: (() -> Void)?
}
```

## 数据模型

### FileEntry

```swift
struct FileEntry: Identifiable, Hashable {
    let id: String
    let url: URL
    let name: String
    let pathExtension: String
    let isDirectory: Bool
    let fileSize: Int64?
    let createdAt: Date?
    let modifiedAt: Date?
}
```

### GTError

```swift
enum GTError: LocalizedError {
    case noImage
    case chatFolderMissing
    case emptyChatFolder(String)
    case noProcessFile
    // ...
}
```

### Formatters

```swift
enum Format {
    static func bytes(_ size: Int64) -> String      // "1.2 MB"
    static func relativePath(_ url: URL, from base: URL) -> String
    static func date(_ date: Date) -> String
    static func dateTime(_ date: Date) -> String
}
```