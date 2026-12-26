import CryptoKit
import Foundation

/// Reads only complete records within the size observed at the start of a
/// scan. Both buffering and individual records are bounded, including when a
/// producer appends continuously or never terminates a malformed line.
enum JSONLReader {
    static let maximumLineBytes = 8 * 1024 * 1024

    static func read(_ path: URL, from offset: UInt64, until limit: UInt64? = nil,
                     onReadError: () -> Void = {},
                     consume: ([String: Any]) -> Bool) -> UInt64 {
        guard let handle = try? FileHandle(forReadingFrom: path) else { onReadError(); return offset }
        defer { try? handle.close() }
        let limit = limit ?? (try? handle.seekToEnd()) ?? offset
        guard (try? handle.seek(toOffset: offset)) != nil else { onReadError(); return offset }
        var position = offset
        var completeOffset = offset
        var line = Data()
        var oversized = false
        do {
            while position < limit {
                let count = Int(min(65_536, limit - position))
                // Foundation's reads and JSON parsing create autoreleased
                // objects. Drain them during the scan, including for a single
                // multi-gigabyte file on a background worker.
                let shouldContinue = try autoreleasepool {
                    guard let chunk = try handle.read(upToCount: count), !chunk.isEmpty else {
                        onReadError()
                        return false
                    }
                    var start = chunk.startIndex
                    while start < chunk.endIndex {
                        let newline = chunk[start...].firstIndex(of: 10)
                        let end = newline ?? chunk.endIndex
                        let bytes = chunk[start..<end]
                        if !oversized {
                            if line.count + bytes.count <= maximumLineBytes { line.append(bytes) }
                            else { oversized = true; line.removeAll(keepingCapacity: false) }
                        }
                        position += UInt64(bytes.count)
                        guard let newline else { break }
                        if !oversized,
                           let record = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                           !consume(record) { return false }
                        position += 1
                        completeOffset = position
                        line.removeAll(keepingCapacity: true)
                        oversized = false
                        start = chunk.index(after: newline)
                    }
                    return true
                }
                if !shouldContinue { break }
            }
        } catch {
            // Leave unread bytes eligible for a later retry.
            onReadError()
        }
        return completeOffset
    }

    static func fingerprint(_ path: URL, through offset: UInt64) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: path) else { return nil }
        defer { try? handle.close() }
        var remaining = offset
        var hash = SHA256()
        while remaining > 0 {
            let count = Int(min(remaining, 65_536))
            let read = autoreleasepool {
                guard let bytes = try? handle.read(upToCount: count), !bytes.isEmpty else { return 0 }
                hash.update(data: bytes)
                return bytes.count
            }
            guard read > 0 else { return nil }
            remaining -= UInt64(read)
        }
        return Data(hash.finalize())
    }
}

/// A shared reader/cache implementation for both providers. Parser state,
/// cumulative counters and quotas persist alongside compact token rollups.
/// Disk metadata detects writes from another app process; unchanged scans do
/// not re-encode or rewrite the cache.
final class JSONLStateCache<State: Codable & Equatable>: @unchecked Sendable {
    private struct Entry: Codable, Equatable {
        var offset: UInt64 = 0
        var fileID: UInt64?
        var size: UInt64 = 0
        var modificationDate: Date?
        var latestTimestamp: Date?
        var prunedBefore: Date?
        var fingerprint: Data?
        var state: State
    }

    private struct Disk: Codable, Equatable {
        var version = 5
        var timeZone: String
        var files: [String: Entry] = [:]
    }

    private struct Memory {
        var disk: Disk
        var diskDate: Date?
        var diskSize: UInt64?
        var needsWrite: Bool
    }

    private struct CopyCandidate: Hashable {
        let offset: UInt64
        let latestTimestamp: Date?
    }

    private let lock = NSLock()
    private var memory: [String: Memory] = [:]
    private let deduplicateCopies: Bool

    init(deduplicateCopies: Bool = false) {
        self.deduplicateCopies = deduplicateCopies
    }

    func states(root: URL, paths: [URL], discoveryComplete: Bool = true, cacheURL: URL?, timeZone: TimeZone, now: Date,
                weekStart: Date,
                initial: @autoclosure () -> State,
                consume: ([String: Any], inout State) -> Bool,
                finalize: (inout State) -> Void) -> (values: [State], readFailed: Bool) {
        lock.lock()
        defer { lock.unlock() }
        let initial = initial()
        if let cacheURL {
            do {
                return try SecureFileStore.withExclusiveLock(for: cacheURL) {
                    update(root: root, paths: paths, discoveryComplete: discoveryComplete, cacheURL: cacheURL, timeZone: timeZone, now: now,
                           weekStart: weekStart, initial: initial, consume: consume, finalize: finalize)
                }
            }
            catch {
                // The disk cache is atomically replaced. We can read the latest
                // complete version and keep using the same memory entry.
                return update(root: root, paths: paths, discoveryComplete: discoveryComplete, cacheURL: cacheURL, timeZone: timeZone, now: now,
                              weekStart: weekStart, mayWrite: false, initial: initial, consume: consume, finalize: finalize)
            }
        }
        return update(root: root, paths: paths, discoveryComplete: discoveryComplete, cacheURL: nil, timeZone: timeZone, now: now,
                      weekStart: weekStart, initial: initial, consume: consume, finalize: finalize)
    }

    private func update(root: URL, paths: [URL], discoveryComplete: Bool, cacheURL: URL?, timeZone: TimeZone, now: Date,
                        weekStart: Date, mayWrite: Bool = true,
                        initial: State, consume: ([String: Any], inout State) -> Bool,
                        finalize: (inout State) -> Void) -> (values: [State], readFailed: Bool) {
        let key = cacheURL?.path ?? root.path
        let attributes = cacheURL.flatMap { try? FileManager.default.attributesOfItem(atPath: $0.path) }
        let diskDate = attributes?[.modificationDate] as? Date
        let diskSize = (attributes?[.size] as? NSNumber)?.uint64Value
        var cached = memory[key]
        if cached == nil || (cacheURL != nil && (cached?.diskDate != diskDate || cached?.diskSize != diskSize)) {
            let decoded = autoreleasepool {
                cacheURL.flatMap { try? Data(contentsOf: $0) }
                    .flatMap { try? JSONDecoder().decode(Disk.self, from: $0) }
            }
            cached = Memory(disk: decoded ?? Disk(timeZone: timeZone.identifier),
                            diskDate: diskDate, diskSize: diskSize, needsWrite: decoded == nil)
        }
        var value = cached!
        let previousDisk = value.disk
        if value.disk.version != 5 || value.disk.timeZone != timeZone.identifier {
            value.disk = Disk(timeZone: timeZone.identifier)
        }
        let retained = Set(paths.map(\.path))
        if discoveryComplete {
            let removed = value.disk.files.keys.filter { !retained.contains($0) }
            for path in removed { value.disk.files.removeValue(forKey: path) }
        }
        var readFailed = !discoveryComplete
        var readablePaths: Set<String> = []
        for path in paths {
            let metadata = autoreleasepool { () -> (size: UInt64, fileID: UInt64?, date: Date?)? in
                guard let attributes = try? FileManager.default.attributesOfItem(atPath: path.path),
                      let size = (attributes[.size] as? NSNumber)?.uint64Value else { return nil }
                return (size, (attributes[.systemFileNumber] as? NSNumber)?.uint64Value,
                        attributes[.modificationDate] as? Date)
            }
            guard let (size, fileID, date) = metadata else {
                readFailed = true
                continue
            }
            let pathKey = path.path
            let previous = value.disk.files[pathKey]
            var entry = previous ?? Entry(state: initial)
            if entry.fileID != fileID || size < entry.size || (size == entry.size && date != entry.modificationDate)
                || (entry.latestTimestamp.map { $0 > now } ?? false)
                || (entry.prunedBefore.map { $0 > weekStart } ?? (entry.offset > 0)) {
                entry = Entry(state: initial)
            }
            var fileReadFailed = false
            let previousOffset = entry.offset
            if size > entry.offset {
                let offset = JSONLReader.read(path, from: entry.offset, until: size,
                                              onReadError: { fileReadFailed = true }) { record in
                    let consumed = consume(record, &entry.state)
                    if consumed, let timestamp = parseTimestamp(record["timestamp"]),
                       timestamp > (entry.latestTimestamp ?? .distantPast) { entry.latestTimestamp = timestamp }
                    return consumed
                }
                if offset != entry.offset { entry.fingerprint = nil }
                entry.offset = offset
            }
            if fileReadFailed { readFailed = true }
            if !fileReadFailed, deduplicateCopies { readablePaths.insert(pathKey) }
            entry.fileID = fileID
            entry.size = size
            entry.modificationDate = date
            if entry.offset != previousOffset || entry.prunedBefore != weekStart {
                finalize(&entry.state)
                entry.prunedBefore = weekStart
            }
            if entry != previous { value.disk.files[pathKey] = entry }
        }
        var duplicates: Set<String> = []
        if deduplicateCopies {
            duplicates = Self.findCopies(in: &value.disk.files, readablePaths: readablePaths)
        }
        let result = value.disk.files.compactMap { path, entry -> State? in
            guard !duplicates.contains(path) else { return nil }
            if entry.prunedBefore == weekStart { return entry.state }
            var state = entry.state
            finalize(&state)
            return state
        }
        if value.disk != previousDisk { value.needsWrite = true }
        if let cacheURL, mayWrite, value.needsWrite {
            do {
                try autoreleasepool {
                    try SecureFileStore.write(JSONEncoder().encode(value.disk), to: cacheURL)
                }
                value.needsWrite = false
                let attributes = try? FileManager.default.attributesOfItem(atPath: cacheURL.path)
                value.diskDate = attributes?[.modificationDate] as? Date
                value.diskSize = (attributes?[.size] as? NSNumber)?.uint64Value
            } catch { /* Retry persistence on the next refresh. */ }
        }
        // Bound namespaces as well as individual records; injected/test roots
        // must not leave permanently retained application-wide state.
        if memory.count >= 8, memory[key] == nil { memory.removeAll(keepingCapacity: true) }
        memory[key] = value
        return (result, readFailed)
    }

    private static func findCopies(in files: inout [String: Entry], readablePaths: Set<String>) -> Set<String> {
        // A byte-identical consumed prefix must have both the same size and
        // latest record time. Only hash candidates and reuse their fingerprints.
        let candidates = Dictionary(grouping: files.keys) { path in
            let entry = files[path]!
            return CopyCandidate(offset: entry.offset, latestTimestamp: entry.latestTimestamp)
        }
        var duplicates: Set<String> = []
        for (candidate, paths) in candidates where candidate.offset > 0 && paths.count > 1 {
            var seen: Set<Data> = []
            let preferredPaths = paths.sorted { lhs, rhs in
                let left = readablePaths.contains(lhs)
                let right = readablePaths.contains(rhs)
                return left == right ? lhs < rhs : left
            }
            for path in preferredPaths {
                var entry = files[path]!
                if entry.fingerprint == nil, readablePaths.contains(path) {
                    entry.fingerprint = JSONLReader.fingerprint(URL(fileURLWithPath: path), through: entry.offset)
                    files[path] = entry
                }
                if let fingerprint = entry.fingerprint, !seen.insert(fingerprint).inserted {
                    duplicates.insert(path)
                }
            }
        }
        return duplicates
    }
}
