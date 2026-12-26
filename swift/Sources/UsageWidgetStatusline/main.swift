import Foundation
import UsageWidgetKit

var stdin = Data()
do {
    while let chunk = try FileHandle.standardInput.read(upToCount: min(16_384, StatuslineHook.maximumInputBytes + 1 - stdin.count)),
          !chunk.isEmpty {
        stdin.append(chunk)
        if stdin.count > StatuslineHook.maximumInputBytes {
            FileHandle.standardError.write(Data("UsageWidgetStatusline: input exceeds size limit\n".utf8))
            exit(1)
        }
    }
} catch {
    FileHandle.standardError.write(Data("UsageWidgetStatusline: could not read input\n".utf8))
    exit(1)
}
let result = StatuslineHook.process(stdin: stdin)
if let payload = result.cachePayload {
    if !StatuslineHook.writeCache(payload) {
        FileHandle.standardError.write(Data("UsageWidgetStatusline: failed to write rate-limit cache\n".utf8))
    }
}
// Opt-in coexistence: replay the exact input to an existing command and
// keep its stdout as the visible status line. No settings are modified.
let arguments = Array(CommandLine.arguments.dropFirst())
if arguments.first == "--passthrough", arguments.count >= 2 {
    let forwarded = CommandRunner.run(executable: URL(fileURLWithPath: arguments[1]),
                                      arguments: Array(arguments.dropFirst(2)),
                                      standardInput: stdin, separateStandardError: true, timeout: 5)
    FileHandle.standardOutput.write(forwarded.stdout)
    FileHandle.standardError.write(forwarded.stderr)
    exit(forwarded.timedOut || forwarded.status < 0 ? 1 : forwarded.status)
} else if !arguments.isEmpty {
    FileHandle.standardError.write(Data("Usage: UsageWidgetStatusline [--passthrough /absolute/command [args...]]\n".utf8))
    exit(2)
} else {
    print(result.line)
}
