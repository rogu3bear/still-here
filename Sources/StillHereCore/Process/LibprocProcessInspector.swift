import Foundation

/// Default inspector: exact start time, ppid, uid, cwd, executable path and argv
/// straight from the kernel, with no subprocess spawns.
public struct LibprocProcessInspector: ProcessInspector {
    private let reads: ProcessReads

    public init() { self.init(reads: .live) }
    init(reads: ProcessReads) { self.reads = reads }

    public func details(for pids: [Int32]) async -> [Int32: ProcessDetails] {
        var result: [Int32: ProcessDetails] = [:]
        for pid in Set(pids) {
            if let details = details(for: pid) { result[pid] = details }
        }
        return result
    }

    private func details(for pid: Int32) -> ProcessDetails? {
        guard case .found(let info) = reads.bsdInfo(pid) else { return nil }
        let args = reads.procArgs(pid).flatMap(ProcArgsParser.parse)
        return ProcessDetails(
            pid: pid,
            ppid: info.ppid,
            uid: info.uid,
            name: info.name,
            startTime: info.startTime,
            executablePath: reads.executablePath(pid) ?? args?.executablePath,
            argv: args?.argv ?? [],
            cwd: reads.currentDirectory(pid),
            agentEnvironment: args?.agentEnvironment ?? [:]
        )
    }
}
