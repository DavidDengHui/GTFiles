import Foundation

// Fixed categories only; never log pairing data or peer messages.
enum DiagnosticLog {
    static let enabledKey = "fakeLocationDetailedDiagnostics"
    static let eventsKey = "fakeLocationDiagnosticEvents"
    private static let lock = NSLock()
    private static var run = "none"
    private static var started = ProcessInfo.processInfo.systemUptime
    static var enabled: Bool {
        UserDefaults.standard.bool(forKey: enabledKey)
    }

    static func begin(_ operation: String) {
        lock.lock()
        defer { lock.unlock() }
        guard enabled else { return }
        run = UUID().uuidString
        started = ProcessInfo.processInfo.systemUptime
        append("begin operation=\(operation)")
        append("os=\(ProcessInfo.processInfo.operatingSystemVersionString)")
    }

    static func event(_ detail: @autoclosure () -> String) {
        lock.lock()
        defer { lock.unlock() }
        guard enabled else { return }
        append(detail())
    }

    private static func append(_ detail: String) {
        let elapsed = Int((ProcessInfo.processInfo.systemUptime - started) * 1000)
        let line = "\(Date().timeIntervalSince1970) run=\(run) +\(elapsed)ms \(detail.prefix(1024))"
        let defaults = UserDefaults.standard
        var entries = defaults.stringArray(forKey: eventsKey) ?? []
        entries.append(line)
        defaults.set(Array(entries.suffix(300)), forKey: eventsKey)
    }

    static func report() -> String {
        lock.lock()
        defer { lock.unlock() }
        return (UserDefaults.standard.stringArray(forKey: eventsKey) ?? []).joined(separator: "\n")
    }

    static func clear() {
        lock.lock()
        defer { lock.unlock() }
        UserDefaults.standard.removeObject(forKey: eventsKey)
    }
}
