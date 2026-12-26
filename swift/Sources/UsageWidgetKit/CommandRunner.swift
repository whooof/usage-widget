import Darwin
import Foundation

public enum CommandRunner {
    public struct Result: Sendable {
        public let status: Int32
        public let stdout: Data
        public let stderr: Data
        public let timedOut: Bool
        public var output: String { String(data: stdout, encoding: .utf8) ?? "" }
    }

    /// Runs a process while continuously draining its merged output. A hard
    /// timeout prevents helper CLIs from blocking the widget's refresh task.
    public static func run(
        executable: URL,
        arguments: [String],
        currentDirectory: URL? = nil,
        standardInput: Data? = nil,
        separateStandardError: Bool = false,
        // Return a request, an empty string to keep listening, or nil to finish.
        exchange: ((String?) -> String?)? = nil,
        timeout: TimeInterval
    ) -> Result {
        func failure(_ message: String) -> Result {
            let bytes = Data(message.utf8)
            return Result(status: -1, stdout: separateStandardError ? Data() : bytes,
                          stderr: separateStandardError ? bytes : Data(), timedOut: false)
        }
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = currentDirectory

        var inputHandle: FileHandle?
        var channel: Int32 = -1
        defer { if channel >= 0 { Darwin.close(channel) } }
        if exchange != nil {
            // Keep stdin open across the app-server initialization handshake.
            var pair: [Int32] = [-1, -1]
            guard socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0 else { return failure("stdin unavailable") }
            channel = pair[0]
            inputHandle = FileHandle(fileDescriptor: pair[1], closeOnDealloc: true)
            var one: Int32 = 1
            guard setsockopt(channel, SOL_SOCKET, SO_NOSIGPIPE, &one, 4) == 0,
                  fcntl(channel, F_SETFD, FD_CLOEXEC) == 0 else { return failure("stdin unavailable") }
            process.standardInput = inputHandle
        } else if standardInput?.isEmpty == true {
            process.standardInput = FileHandle.nullDevice
        } else if let standardInput {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let path = directory.appendingPathComponent("stdin")
            defer { try? FileManager.default.removeItem(at: directory) }
            do {
                try SecureFileStore.write(standardInput, to: path)
                inputHandle = try FileHandle(forReadingFrom: path)
                try FileManager.default.removeItem(at: path)
                process.standardInput = inputHandle
            } catch {
                try? FileManager.default.removeItem(at: path)
                return failure("failed to prepare process input")
            }
        }
        defer { try? inputHandle?.close() }
        let stdoutPipe = Pipe()
        let stderrPipe = separateStandardError ? Pipe() : nil
        let pipes = [stdoutPipe] + (stderrPipe.map { [$0] } ?? [])
        defer {
            for pipe in pipes {
                try? pipe.fileHandleForReading.close()
                try? pipe.fileHandleForWriting.close()
            }
        }
        for pipe in pipes {
            let descriptor = pipe.fileHandleForReading.fileDescriptor
            let flags = fcntl(descriptor, F_GETFL)
            guard flags >= 0, fcntl(descriptor, F_SETFL, flags | O_NONBLOCK) == 0 else {
                return failure("failed to configure process output")
            }
        }
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe ?? stdoutPipe
        var stdout = Data()
        var stderr = Data()
        func drain(_ pipe: Pipe, into output: inout Data) {
            let descriptor = pipe.fileHandleForReading.fileDescriptor
            var bytes = [UInt8](repeating: 0, count: 16_384)
            // Also bound each drain so a continuously noisy child cannot
            // prevent the timeout from being checked.
            for _ in 0..<64 {
                let count = Darwin.read(descriptor, &bytes, bytes.count)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { break }
                let remaining = max(1_000_000 - output.count, 0)
                if remaining > 0 { output.append(contentsOf: bytes.prefix(min(count, remaining))) }
            }
        }
        func drainOutput() {
            drain(stdoutPipe, into: &stdout)
            if let stderrPipe { drain(stderrPipe, into: &stderr) }
        }

        do {
            try process.run()
        } catch {
            return failure("failed to launch: \(error.localizedDescription)")
        }

        for pipe in pipes { try? pipe.fileHandleForWriting.close() }
        var offset = 0
        func respond(_ line: String?) -> Bool {
            guard let request = exchange?(line) else { return false }
            if request.isEmpty { return true }
            let bytes = Data((request + "\n").utf8)
            return bytes.withUnsafeBytes { Darwin.send(channel, $0.baseAddress, $0.count, MSG_DONTWAIT) == $0.count }
        }
        var finished = exchange != nil && !respond(nil)
        func consumeLines() {
            guard exchange != nil else { return }
            while !finished, let end = stdout[offset...].firstIndex(of: 10) {
                finished = !respond(String(decoding: stdout[offset..<end], as: UTF8.self))
                offset = end + 1
            }
        }
        let duration = timeout.isFinite ? max(timeout, 0.1) : 15
        let deadline = ProcessInfo.processInfo.systemUptime + duration
        while process.isRunning && ProcessInfo.processInfo.systemUptime < deadline {
            drainOutput()
            consumeLines()
            if finished || (exchange != nil && stdout.count >= 1_000_000) { break }
            Thread.sleep(forTimeInterval: 0.02)
        }

        let timedOut = process.isRunning && !finished
        if channel >= 0 { shutdown(channel, SHUT_WR) }
        if process.isRunning {
            process.terminate()
            let terminateDeadline = ProcessInfo.processInfo.systemUptime + 0.5
            while process.isRunning && ProcessInfo.processInfo.systemUptime < terminateDeadline {
                drainOutput()
                Thread.sleep(forTimeInterval: 0.02)
            }
            if process.isRunning {
                Darwin.kill(process.processIdentifier, SIGKILL)
            }
        }
        process.waitUntilExit()
        // Do not wait for EOF: descendants may retain the write end after
        // the direct child exits. Read only bytes already available.
        drainOutput()
        consumeLines()

        return Result(
            status: process.terminationStatus,
            stdout: stdout,
            stderr: stderr,
            timedOut: timedOut
        )
    }
}
