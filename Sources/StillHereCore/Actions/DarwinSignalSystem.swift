import Darwin

/// Live `kill(2)` + libproc implementation.
public struct DarwinSignalSystem: SignalSystem {
    private let identity: @Sendable () -> (pid: Int32, uid: UInt32)
    private let reads: ProcessReads
    private let signalResult: @Sendable (Int32, Int32) -> Int32

    public init() {
        self.init(identity: { (getpid(), getuid()) }, reads: .live) { pid, signal in
            kill(pid, signal) == 0 ? 0 : errno
        }
    }

    init(identity: @escaping @Sendable () -> (Int32, UInt32), reads: ProcessReads,
         signalResult: @escaping @Sendable (Int32, Int32) -> Int32) {
        self.identity = identity
        self.reads = reads
        self.signalResult = signalResult
    }

    public var ownPID: Int32 { identity().pid }
    public var ownUID: UInt32 { identity().uid }

    public func send(_ signal: Int32, to pid: Int32) -> Int32 {
        signalResult(pid, signal)
    }

    public func isAlive(_ pid: Int32) -> Bool {
        let result = send(0, to: pid)
        return result == 0 || result == EPERM
    }

    public func lookup(_ pid: Int32) -> ProcessLookup {
        switch reads.bsdInfo(pid) {
        case .found(let info): .found(LiveProcess(startTime: info.startTime, name: info.name, uid: info.uid))
        case .notFound: .notFound
        case .denied: .denied
        case .failed(let code): .failed(errno: code)
        }
    }
}
