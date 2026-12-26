import Foundation

/// Small rotating file logger so background refresh behavior (the periodic
/// scan, the explicit "Refresh from Claude" subprocess and its stdout/stderr)
/// can be inspected after the fact without attaching a debugger or digging
/// through Console.app. Rotates by size rather than date since a single
/// hung/looping refresh can otherwise blow past a daily rotation in minutes.
public enum AppLog {
    public static let logDir = Config.configDir.appendingPathComponent("logs", isDirectory: true)
    public static let logPath = logDir.appendingPathComponent("app.log")

    private static let maxBytes = 1_000_000
    private static let maxBackups = 3
    private static let lock = NSLock()
    /// Every access is made while `lock` is held, so the compiler's data-race
    /// check doesn't apply here despite the formatter's mutable internals.
    private nonisolated(unsafe) static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    public static func log(_ message: String, category: String = "app") {
        lock.lock()
        defer { lock.unlock() }
        let fm = FileManager.default
        do {
            try fm.createDirectory(
                at: logDir,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: logDir.path)
            rotateIfNeeded(fm)
            if !fm.fileExists(atPath: logPath.path) {
                guard fm.createFile(
                    atPath: logPath.path,
                    contents: nil,
                    attributes: [.posixPermissions: 0o600]
                ) else { return }
            }
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: logPath.path)
            let line = "[\(iso.string(from: Date()))] [\(category)] \(message)\n"
            guard let data = line.data(using: .utf8) else { return }
            let handle = try FileHandle(forWritingTo: logPath)
            defer { try? handle.close() }
            handle.seekToEndOfFile()
            handle.write(data)
        } catch {
            // Best-effort: logging must never crash or block the app it's diagnosing.
        }
    }

    private static func rotateIfNeeded(_ fm: FileManager) {
        guard let size = (try? fm.attributesOfItem(atPath: logPath.path))?[.size] as? Int,
              size > maxBytes
        else { return }
        try? fm.removeItem(at: logDir.appendingPathComponent("app.log.\(maxBackups)"))
        for i in stride(from: maxBackups - 1, through: 1, by: -1) {
            let src = logDir.appendingPathComponent("app.log.\(i)")
            let dst = logDir.appendingPathComponent("app.log.\(i + 1)")
            try? fm.moveItem(at: src, to: dst)
        }
        try? fm.moveItem(at: logPath, to: logDir.appendingPathComponent("app.log.1"))
    }

    /// Current log plus rotated backups, oldest first, trimmed to the last
    /// `maxBytes` so a large history doesn't stall the log viewer.
    public static func tail(maxBytes: Int = 200_000) -> String {
        lock.lock()
        defer { lock.unlock() }
        let fm = FileManager.default
        var files: [URL] = []
        for i in stride(from: maxBackups, through: 1, by: -1) {
            let url = logDir.appendingPathComponent("app.log.\(i)")
            if fm.fileExists(atPath: url.path) { files.append(url) }
        }
        files.append(logPath)

        var remaining = max(maxBytes, 0)
        var chunks: [String] = []
        for file in files.reversed() where remaining > 0 {
            guard let size = ((try? fm.attributesOfItem(atPath: file.path))?[.size] as? NSNumber)?.uint64Value,
                  let handle = try? FileHandle(forReadingFrom: file)
            else { continue }
            defer { try? handle.close() }
            let byteCount = min(UInt64(remaining), size)
            guard (try? handle.seek(toOffset: size - byteCount)) != nil else { continue }
            let data = handle.readDataToEndOfFile()
            chunks.append(String(decoding: data, as: UTF8.self))
            remaining -= data.count
        }
        return chunks.reversed().joined()
    }

    public static func clear() {
        lock.lock()
        defer { lock.unlock() }
        let fm = FileManager.default
        try? fm.removeItem(at: logPath)
        for i in 1...maxBackups {
            try? fm.removeItem(at: logDir.appendingPathComponent("app.log.\(i)"))
        }
    }
}
