import Foundation
import Synchronization

/// Captured result of a finished command.
public struct CommandOutput: Sendable, Hashable {
    public var status: Int32
    public var stdout: Data

    public init(status: Int32, stdout: Data) {
        self.status = status
        self.stdout = stdout
    }

    public var text: String { String(decoding: stdout, as: UTF8.self) }
}

public enum SubprocessError: Error, Sendable, Equatable {
    case launchFailed(executable: String, message: String)
    case timedOut(executable: String)
    case cancelled(executable: String)
}

/// Runs an external command. Injected so parsers' callers can be tested with canned output.
public protocol CommandRunner: Sendable {
    func run(_ executable: String, _ arguments: [String], timeout: Duration) async throws -> CommandOutput
}

/// `Process` + `Pipe` runner. Never blocks the calling thread: stdout is drained on a
/// background queue (so a full pipe cannot deadlock) and completion resumes a continuation.
/// The process is terminated on timeout or task cancellation.
public struct Subprocess: CommandRunner {
    typealias Factory = @Sendable (String, [String], Pipe) -> any ChildProcess
    private let makeChild: Factory

    public init() { self.init(makeChild: FoundationChild.init) }
    init(makeChild: @escaping Factory) { self.makeChild = makeChild }

    public func run(_ executable: String, _ arguments: [String], timeout: Duration = .seconds(5)) async throws -> CommandOutput {
        let job = Job(executable: executable, arguments: arguments, makeChild: makeChild)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                job.start(timeout: timeout, continuation: continuation)
            }
        } onCancel: {
            job.stop(reason: .cancelled)
        }
    }
}

protocol ChildProcess: Sendable {
    func start(onExit: @escaping @Sendable () -> Void) throws
    func terminate()
    var isRunning: Bool { get }
    var terminationStatus: Int32 { get }
}

private final class FoundationChild: ChildProcess {
    private let process = Process()

    init(executable: String, arguments: [String], pipe: Pipe) {
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.standardOutput = pipe
    }

    func start(onExit: @escaping @Sendable () -> Void) throws {
        process.terminationHandler = { _ in onExit() }
        try process.run()
    }

    func terminate() { process.terminate() }
    var isRunning: Bool { process.isRunning }
    var terminationStatus: Int32 { process.terminationStatus }
}

private final class Job: Sendable {
    enum StopReason: Sendable { case timedOut, cancelled }

    private struct State {
        var stopReason: StopReason?
        var started = false
        var finished = false
    }

    private let executable: String
    private let process: any ChildProcess
    private let pipe = Pipe()
    private let state = Mutex(State())
    private let output = Mutex(Data())

    init(executable: String, arguments: [String], makeChild: Subprocess.Factory) {
        self.executable = executable
        process = makeChild(executable, arguments, pipe)
    }

    func start(timeout: Duration, continuation: CheckedContinuation<CommandOutput, any Error>) {
        if let reason = state.withLock({ $0.stopReason }) {
            continuation.resume(throwing: error(for: reason))
            return
        }
        let group = DispatchGroup()
        group.enter() // termination
        group.enter() // stdout drained
        do {
            // The group's notification retains the job until both exit and EOF.
            try process.start { [weak self] in
                self?.state.withLock { $0.finished = true }
                group.leave()
            }
        } catch {
            continuation.resume(throwing: SubprocessError.launchFailed(executable: executable, message: "\(error)"))
            return
        }
        // A stop requested between the check above and run() must still take effect.
        let pendingStop = state.withLock { state -> Bool in
            state.started = true
            return state.stopReason != nil
        }
        if pendingStop { process.terminate() }

        let reader = pipe.fileHandleForReading
        DispatchQueue.global(qos: .utility).async { [self] in
            let data = (try? reader.readToEnd()) ?? Data()
            output.withLock { $0 = data }
            group.leave()
        }
        let timer = DispatchWorkItem { [weak self] in self?.stop(reason: .timedOut) }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout.timeInterval, execute: timer)

        group.notify(queue: .global(qos: .utility)) { [self] in
            timer.cancel()
            if let reason = state.withLock({ $0.stopReason }) {
                continuation.resume(throwing: error(for: reason))
            } else {
                continuation.resume(returning: CommandOutput(
                    status: process.terminationStatus,
                    stdout: output.withLock { $0 }
                ))
            }
        }
    }

    func stop(reason: StopReason) {
        let shouldTerminate = state.withLock { state -> Bool in
            guard !state.finished else { return false }
            if state.stopReason == nil { state.stopReason = reason }
            return state.started
        }
        if shouldTerminate, process.isRunning { process.terminate() }
    }

    private func error(for reason: StopReason) -> SubprocessError {
        switch reason {
        case .timedOut: .timedOut(executable: executable)
        case .cancelled: .cancelled(executable: executable)
        }
    }
}

extension Duration {
    /// Seconds as a `TimeInterval`.
    public var timeInterval: TimeInterval {
        let (seconds, attoseconds) = components
        return TimeInterval(seconds) + TimeInterval(attoseconds) / 1e18
    }
}
