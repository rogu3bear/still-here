import Foundation
import Synchronization
import Testing
@testable import StillHereCore

@Suite struct UptimeFormatterTests {
    @Test(arguments: [
        (0.0, "0s"), (42.9, "42s"), (60, "1m"), (12 * 60 + 59, "12m"), (3_600, "1h"),
        (3 * 3_600 + 5 * 60, "3h 5m"), (86_400, "1d"), (2 * 86_400 + 4 * 3_600 + 59, "2d 4h"), (-5, "0s"),
    ] as [(TimeInterval, String)])
    func formats(_ interval: TimeInterval, _ expected: String) {
        #expect(UptimeFormatter.string(from: interval) == expected)
    }

    @Test func nonFiniteIsZero() {
        #expect(UptimeFormatter.string(from: .infinity) == "0s")
        #expect(UptimeFormatter.string(from: .nan) == "0s")
    }
}

/// Retains the real pipe, async drain, deadlines and cancellation path in Job.
private final class FixtureChild: ChildProcess {
    struct MissingTool: Error, CustomStringConvertible {
        let description = "fixture executable missing"
    }

    enum Behavior: Sendable {
        case exit(Int32, Data)
        case wait(AsyncStream<Void>.Continuation)
        case missing
    }

    let behavior: Behavior
    let writer: FileHandle
    let pendingExit = Mutex<(@Sendable () -> Void)?>(nil)

    init(_ behavior: Behavior, pipe: Pipe) {
        self.behavior = behavior
        writer = pipe.fileHandleForWriting
    }

    var isRunning: Bool { pendingExit.withLock { $0 != nil } }
    var terminationStatus: Int32 {
        if case .exit(let status, _) = behavior { return status }
        return 15
    }

    func start(onExit: @escaping @Sendable () -> Void) throws {
        switch behavior {
        case .missing: throw MissingTool()
        case .exit(_, let data):
            DispatchQueue.global().async { [writer] in
                writer.write(data)
                writer.closeFile()
                onExit()
            }
        case .wait(let started):
            pendingExit.withLock { $0 = onExit }
            started.yield(())
            started.finish()
        }
    }

    func terminate() {
        let exit = pendingExit.withLock { callback in
            defer { callback = nil }
            return callback
        }
        writer.closeFile()
        exit?()
    }
}

@Suite struct SubprocessTests {
    private func runner(_ behavior: FixtureChild.Behavior) -> Subprocess {
        Subprocess { executable, arguments, pipe in
            #expect(executable == "/fixture/tool")
            #expect(arguments == ["hello", "world"])
            return FixtureChild(behavior, pipe: pipe)
        }
    }

    @Test func capturesStdoutAndStatus() async throws {
        let output = try await runner(.exit(0, Data("hello world\n".utf8))).run("/fixture/tool", ["hello", "world"], timeout: .seconds(5))
        #expect(output.status == 0)
        #expect(output.text == "hello world\n")
    }

    @Test func reportsNonZeroExit() async throws {
        let output = try await runner(.exit(3, Data())).run("/fixture/tool", ["hello", "world"], timeout: .seconds(5))
        #expect(output.status == 3)
        #expect(output.stdout.isEmpty)
    }

    @Test func drainsLargeOutputWithoutDeadlock() async throws {
        // 1 MB is far larger than a pipe buffer.
        let payload = Data(repeating: 0xAB, count: 1_048_576)
        let output = try await runner(.exit(0, payload)).run("/fixture/tool", ["hello", "world"], timeout: .seconds(5))
        #expect(output.stdout.count == 1_048_576)
        #expect(output.stdout == payload)
    }

    @Test func timesOut() async {
        let started = AsyncStream<Void>.makeStream()
        let clock = ContinuousClock()
        let start = clock.now
        await #expect(throws: SubprocessError.timedOut(executable: "/fixture/tool")) {
            try await runner(.wait(started.continuation)).run("/fixture/tool", ["hello", "world"], timeout: .milliseconds(200))
        }
        #expect(clock.now - start < .seconds(3))
    }

    @Test func cancellationTerminatesTheProcess() async {
        let started = AsyncStream<Void>.makeStream()
        let task = Task { try await runner(.wait(started.continuation)).run("/fixture/tool", ["hello", "world"], timeout: .seconds(20)) }
        for await _ in started.stream { break }
        task.cancel()
        let result = await task.result
        #expect(throws: SubprocessError.cancelled(executable: "/fixture/tool")) { try result.get() }
    }

    @Test func missingExecutableFailsToLaunch() async {
        await #expect(throws: SubprocessError.launchFailed(
            executable: "/fixture/tool", message: "fixture executable missing"
        )) {
            try await runner(.missing).run("/fixture/tool", ["hello", "world"], timeout: .seconds(1))
        }
    }
}

@Suite struct LibprocProcessInspectorTests {
    @Test func inspectsFixtureProcess() async throws {
        let pid = ProcessFixture.pid
        let details = await LibprocProcessInspector(reads: ProcessFixture.reads).details(for: [pid, pid, 999_999])
        #expect(details.keys.sorted() == [pid])
        let me = try #require(details[pid])
        #expect(me.ppid == 42)
        #expect(me.uid == ProcessFixture.uid)
        #expect(me.cwd == "/fixture/project")
        #expect(me.argv == ["node", "app.js"])
        #expect(me.executablePath == "/fixture/bin/node")
        #expect(!me.startTimeIsApproximate)
        #expect(me.startTime == ProcessFixture.start)
        #expect(try #require(me.startTime) < Date())
    }
}
