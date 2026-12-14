import Foundation
import Darwin

private func crashReportPath() -> String {
    FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("last_crash.txt").path
}

private func handleException(_ exception: NSException) {
    let text = """
    === Uncaught Objective-C exception ===
    \(exception.name.rawValue): \(exception.reason ?? "")
    \(exception.callStackSymbols.joined(separator: "\n"))
    """
    try? text.write(toFile: crashReportPath(), atomically: true, encoding: .utf8)
}

private func handleSignal(_ signum: Int32) {
    let fd = open(crashReportPath(), O_WRONLY | O_CREAT | O_TRUNC, 0o644)
    if fd >= 0 {
        let header = "=== Signal \(signum) ===\n"
        _ = header.withCString { write(fd, $0, strlen($0)) }
        var frames = [UnsafeMutableRawPointer?](repeating: nil, count: 64)
        let count = backtrace(&frames, 64)
        backtrace_symbols_fd(&frames, count, fd)
        close(fd)
    }
    signal(signum, SIG_DFL)
    raise(signum)
}

/// Writes the last fatal crash (ObjC exception or signal) to Documents so it
/// can be exported from Settings on devices where analytics logs are hard to
/// reach (sideloaded / container installs).
enum CrashReporter {
    static var fileURL: URL { URL(fileURLWithPath: crashReportPath()) }

    static func install() {
        NSSetUncaughtExceptionHandler(handleException)
        for sig in [SIGABRT, SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGTRAP] {
            signal(sig, handleSignal)
        }
    }

    static func lastReport() -> String? {
        try? String(contentsOf: fileURL, encoding: .utf8)
    }

    static func clear() {
        try? FileManager.default.removeItem(at: fileURL)
    }
}
