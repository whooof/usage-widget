import Darwin
import Foundation

/// Writes private application data atomically and with explicit permissions.
///
/// `Data.write(options: .atomic)` writes a sibling temporary file and renames it
/// into place, so readers never observe a partially-written JSON document.
enum SecureFileStore {
    static func write(_ data: Data, to url: URL) throws {
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    static func withExclusiveLock<T>(for url: URL, timeout: TimeInterval = 2,
                                     _ operation: () throws -> T) throws -> T {
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        let lockPath = url.appendingPathExtension("lock").path
        let descriptor = Darwin.open(lockPath, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, S_IRUSR | S_IWUSR)
        guard descriptor >= 0 else {
            throw CocoaError(.fileWriteUnknown)
        }
        defer { Darwin.close(descriptor) }
        guard fchmod(descriptor, S_IRUSR | S_IWUSR) == 0 else { throw CocoaError(.fileWriteUnknown) }
        let deadline = Date().addingTimeInterval(timeout.isFinite ? max(timeout, 0.01) : 2)
        while flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
            guard (errno == EWOULDBLOCK || errno == EAGAIN), Date() < deadline else {
                throw CocoaError(.fileWriteUnknown)
            }
            Thread.sleep(forTimeInterval: 0.01)
        }
        defer { flock(descriptor, LOCK_UN) }
        return try operation()
    }
}
