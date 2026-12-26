import Foundation
import Testing
@testable import UsageWidgetKit

@Suite(.serialized)
struct CommandRunnerTests {
    @Test
    func testCapturesOutputAndExitStatus() {
        let result = CommandRunner.run(
            executable: URL(fileURLWithPath: "/usr/bin/printf"),
            arguments: ["hello"],
            timeout: 2
        )
        #expect(result.status == 0)
        #expect(result.output == "hello")
        #expect(!(result.timedOut))
    }

    @Test
    func testTerminatesProcessAtTimeout() {
        let start = Date()
        let result = CommandRunner.run(
            executable: URL(fileURLWithPath: "/bin/sleep"),
            arguments: ["2"],
            timeout: 0.1
        )
        #expect(result.timedOut)
        #expect(Date().timeIntervalSince(start) < 1.5)
    }

    @Test
    func doesNotWaitForDescendantToCloseOutput() {
        let start = Date()
        let result = CommandRunner.run(
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "sleep 2 & printf done"],
            timeout: 0.2
        )
        #expect(result.status == 0)
        #expect(result.output == "done")
        #expect(Date().timeIntervalSince(start) < 1)
    }

    @Test
    func drainsOutputBeyondCaptureLimit() {
        let result = CommandRunner.run(
            executable: URL(fileURLWithPath: "/usr/bin/head"),
            arguments: ["-c", "1200000", "/dev/zero"],
            timeout: 3
        )
        #expect(result.status == 0)
        #expect(!result.timedOut)
        #expect(result.output.utf8.count == 1_000_000)
    }
}
