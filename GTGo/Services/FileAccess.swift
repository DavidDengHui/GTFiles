import Foundation

/// Wraps a sandbox-escaped path to the Guangtie 2.0 data container.
/// Access is obtained via worse_query (iOS 26+) or hotd0g fallback.
final class FileAccess: @unchecked Sendable {
    let containerURL: URL
    let resourceURL: URL
    let documentsURL: URL
    let mode: GuangtieAccessMode

    init(containerURL: URL, mode: GuangtieAccessMode) {
        self.containerURL = containerURL
        self.mode = mode
        documentsURL = containerURL.appendingPathComponent("Documents", isDirectory: true)
        resourceURL = documentsURL.appendingPathComponent("Resource", isDirectory: true)
    }

    /// Ensure the container is accessible for subsequent FileManager operations.
    @discardableResult
    func ensureAccess() -> Bool {
        SandboxEscape.shared().grantAccess(containerURL.path)
    }

    // API compatibility with the old lock-based open/close pattern.
    // These are no-ops now since worse_query tokens are consumed once and cached.
    func open() { _ = ensureAccess() }
    func close() {}
    @discardableResult
    func withOpen<T>(_ body: () throws -> T) rethrows -> T {
        _ = ensureAccess()
        return try body()
    }

    /// Whether the container opens at all (Documents exists).
    var isContainerAccessible: Bool {
        ensureAccess()
        return FileManager.default.fileExists(atPath: documentsURL.path)
    }

    /// Best-effort access check.
    var isReachable: Bool {
        ensureAccess()
        return FileManager.default.fileExists(atPath: resourceURL.path)
    }
}

enum GuangtieAccessMode {
    case direct    // Already accessible (TrollStore / jailbreak)
    case escaped   // Granted via sandbox escape
}

enum GuangtieAccess {
    static let containerIdentifier = "com.weaver.emobile10"

    static func findDirectContainer() -> URL? {
        let parent = URL(fileURLWithPath: "/private/var/mobile/Containers/Data/Application", isDirectory: true)
        guard let candidates = try? FileManager.default.contentsOfDirectory(at: parent, includingPropertiesForKeys: [.isDirectoryKey], options: []) else {
            return nil
        }
        for candidate in candidates {
            let metadata = candidate.appendingPathComponent(".com.apple.mobile_container_manager.metadata.plist")
            guard let data = try? Data(contentsOf: metadata),
                  let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
                  let identifier = plist["MCMMetadataIdentifier"] as? String,
                  identifier == containerIdentifier else {
                continue
            }
            let documents = candidate.appendingPathComponent("Documents", isDirectory: true)
            if (try? FileManager.default.contentsOfDirectory(atPath: documents.path)) != nil {
                return candidate
            }
        }
        return nil
    }

    static func isIPNamedFolder(_ name: String) -> Bool {
        name.range(of: #"^\d{1,3}(\.\d{1,3}){3}_"#, options: .regularExpression) != nil
    }

    static func isNumericChatFolder(_ name: String) -> Bool {
        name.range(of: #"^\d{6,}$"#, options: .regularExpression) != nil
    }
}