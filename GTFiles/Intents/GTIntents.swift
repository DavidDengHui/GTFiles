import AppIntents

struct ShareLatestChatIntent: AppIntent {
    static var title: LocalizedStringResource = "分享最新聊天文件"
    static var description = IntentDescription("定位广铁通 2.0 最新的聊天文件夹，并直接弹出系统分享面板。")
    static var openAppWhenRun: Bool = true

    func perform() async throws -> some IntentResult {
        await AppRouter.shared.enqueue(.latestChat)
        return .result()
    }
}

struct ShareLatestProcessIntent: AppIntent {
    static var title: LocalizedStringResource = "分享最新流程文件"
    static var description = IntentDescription("定位广铁通 2.0 Documents/Resource 根目录中的最新文件，并直接弹出系统分享面板。")
    static var openAppWhenRun: Bool = true

    func perform() async throws -> some IntentResult {
        await AppRouter.shared.enqueue(.latestProcess)
        return .result()
    }
}

struct PreviewLatestChatImageIntent: AppIntent {
    static var title: LocalizedStringResource = "查看最新聊天图片"
    static var description = IntentDescription("定位广铁通 2.0 聊天图片缓存中最新的图片，并在应用内预览。")
    static var openAppWhenRun: Bool = true

    func perform() async throws -> some IntentResult {
        await AppRouter.shared.enqueue(.latestChatImage)
        return .result()
    }
}

struct OpenBrowserIntent: AppIntent {
    static var title: LocalizedStringResource = "浏览广铁通目录"
    static var description = IntentDescription("打开广铁通 2.0 的文件浏览器。")
    static var openAppWhenRun: Bool = true

    func perform() async throws -> some IntentResult {
        await AppRouter.shared.enqueue(.browse)
        return .result()
    }
}

struct OpenSearchIntent: AppIntent {
    static var title: LocalizedStringResource = "搜索应用文件"
    static var description = IntentDescription("在广铁通 2.0 的 Documents/Resource 及子目录中搜索文件。")
    static var openAppWhenRun: Bool = true

    func perform() async throws -> some IntentResult {
        await AppRouter.shared.enqueue(.search)
        return .result()
    }
}

struct OpenFavoritesIntent: AppIntent {
    static var title: LocalizedStringResource = "我的收藏"
    static var description = IntentDescription("打开收藏的文件和文件夹。")
    static var openAppWhenRun: Bool = true

    func perform() async throws -> some IntentResult {
        await AppRouter.shared.enqueue(.favorites)
        return .result()
    }
}

struct GTFilesShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ShareLatestChatIntent(),
            phrases: [
                "用\(.applicationName)分享最新聊天文件",
                "让\(.applicationName)分享最新聊天文件",
            ],
            shortTitle: "最新聊天文件",
            systemImageName: "bubble.left.and.bubble.right.fill"
        )
        AppShortcut(
            intent: ShareLatestProcessIntent(),
            phrases: [
                "用\(.applicationName)分享最新流程文件",
                "让\(.applicationName)分享最新流程文件",
            ],
            shortTitle: "最新流程文件",
            systemImageName: "doc.text.fill"
        )
        AppShortcut(
            intent: PreviewLatestChatImageIntent(),
            phrases: [
                "用\(.applicationName)查看最新聊天图片",
                "让\(.applicationName)打开最新聊天图片",
            ],
            shortTitle: "最新聊天图片",
            systemImageName: "bubble.left.and.bubble.right"
        )
        AppShortcut(
            intent: OpenBrowserIntent(),
            phrases: [
                "用\(.applicationName)浏览广铁通目录",
                "打开\(.applicationName)目录",
            ],
            shortTitle: "浏览目录",
            systemImageName: "folder"
        )
        AppShortcut(
            intent: OpenSearchIntent(),
            phrases: [
                "用\(.applicationName)搜索应用文件",
                "在\(.applicationName)中搜索文件",
            ],
            shortTitle: "搜索文件",
            systemImageName: "magnifyingglass"
        )
        AppShortcut(
            intent: OpenFavoritesIntent(),
            phrases: [
                "用\(.applicationName)打开我的收藏",
                "查看\(.applicationName)的收藏",
            ],
            shortTitle: "我的收藏",
            systemImageName: "star.fill"
        )
    }
}
