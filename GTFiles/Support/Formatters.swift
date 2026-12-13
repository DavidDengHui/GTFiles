import Foundation

enum Format {
    static func bytes(_ value: Int64?) -> String {
        guard let value, value >= 0 else { return "—" }
        if value == 0 { return "0 KB" }
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.includesUnit = true
        formatter.isAdaptive = true
        return formatter.string(fromByteCount: value)
    }

    private static let listDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy/M/d HH:mm"
        return formatter
    }()

    private static let detailDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy年M月d日 HH:mm:ss"
        return formatter
    }()

    static func listDate(_ date: Date?) -> String {
        guard let date else { return "—" }
        return listDateFormatter.string(from: date)
    }

    static func detailDate(_ date: Date?) -> String {
        guard let date else { return "—" }
        return detailDateFormatter.string(from: date)
    }

    static func relativePath(_ url: URL, from base: URL?) -> String {
        guard let base else { return url.path }
        let basePath = base.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        guard path.hasPrefix(basePath) else { return url.lastPathComponent }
        var relative = String(path.dropFirst(basePath.count))
        while relative.hasPrefix("/") { relative.removeFirst() }
        return relative.isEmpty ? url.lastPathComponent : relative
    }
}
