import Foundation

enum GTError: LocalizedError {
    case noAccess
    case resourceMissing
    case chatFolderMissing
    case emptyChatFolder(String)
    case noProcessFile
    case noImage
    case fileMissing(String)
    case renameConflict(String)
    case invalidName
    case bookmarkFailed
    case copyIntoSelf

    var errorDescription: String? {
        switch self {
        case .noAccess:
            return "尚未授权访问广铁通 2.0 的文件目录。"
        case .resourceMissing:
            return "未找到 Documents/Resource 文件夹，请确认已选择广铁通 2.0 的根文件夹。"
        case .chatFolderMissing:
            return "Resource 中没有找到聊天文件夹。"
        case .emptyChatFolder(let name):
            return "“\(name)”文件夹中没有可分享的文件。"
        case .noProcessFile:
            return "Resource 根目录中没有找到流程文件。"
        case .noImage:
            return "应用数据中没有找到图片。"
        case .fileMissing(let name):
            return "文件“\(name)”已不存在。"
        case .renameConflict(let name):
            return "“\(name)”已存在，请换一个名称。"
        case .invalidName:
            return "名称无效。"
        case .bookmarkFailed:
            return "无法保存文件夹授权，请重试。"
        case .copyIntoSelf:
            return "不能把文件夹复制或移动到它自己的内部。"
        }
    }
}
