import Foundation
import Synchronization
import Testing
@testable import StillHereCore

struct StubListenerSource: ListenerSource {
    var records: [ListenerRecord]
    func listeners() async throws -> [ListenerRecord] { records }
}

struct StubInspector: ProcessInspector {
    var table: [Int32: ProcessDetails]
    func details(for pids: [Int32]) async -> [Int32: ProcessDetails] {
        table.filter { pids.contains($0.key) }
    }
}

final class RecordingProber: HTTPProber {
    private let calls = Mutex<[(Int, [Binding])]>([])
    var recorded: [(Int, [Binding])] { calls.withLock { $0 } }

    func probe(port: Int, bindings: [Binding]) async -> ProbeResult {
        calls.withLock { $0.append((port, bindings)) }
        return ProbeResult(host: ProbeHosts.hosts(for: bindings)[0], status: 200, title: "Port \(port)")
    }
}

@Suite struct DefaultServerDetectorTests {
    @Test func scanEndToEndWithFakes() async throws {
        let home = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: home) }
        let shop = home.appending(path: "Projects/shop")
        try FileManager.default.createDirectory(at: shop.appending(path: "src"), withIntermediateDirectories: true)
        try #"{"devDependencies":{"vite":"6"}}"#.write(to: shop.appending(path: "package.json"), atomically: true, encoding: .utf8)
        let site = home.appending(path: "Downloads/site")
        try FileManager.default.createDirectory(at: site, withIntermediateDirectories: true)

        let records = LsofListenParser.parse(try Fixture.text("lsof-listen-dev.txt"))
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let inspector = StubInspector(table: [
            70_001: ProcessDetails(pid: 70_001, ppid: 69_990, name: "node", startTime: start,
                                   executablePath: "/usr/local/bin/node", argv: ["node", "server.mjs"],
                                   cwd: shop.appending(path: "src").path),
            70_030: ProcessDetails(pid: 70_030, name: "Python", startTime: start,
                                   executablePath: "/opt/homebrew/Frameworks/Python.framework/Versions/3.13/Resources/Python.app/Contents/MacOS/Python",
                                   argv: ["Python", "-m", "http.server", "8765"], cwd: site.path),
            70_050: ProcessDetails(pid: 70_050, name: "postgres", executablePath: "/opt/homebrew/bin/postgres", cwd: "/opt/homebrew/var/postgresql@17"),
            70_040: ProcessDetails(pid: 70_040, name: "Python", argv: ["python3", "-m", "flask", "run"], cwd: home.appending(path: "api").path),
        ])
        let prober = RecordingProber()
        let detector = DefaultServerDetector(
            listenerSource: StubListenerSource(records: records),
            inspector: inspector,
            prober: prober,
            homeDirectory: home.path
        )

        let entries = try await detector.scan(config: .defaults)
        #expect(entries.map(\.port) == [5000, 5173, 5432, 8765, 8767, 8769])

        let vite = try #require(entries.first { $0.port == 5173 })
        #expect(vite.framework == FrameworkGuess(name: "Vite", source: .manifest))
        #expect(vite.project?.displayName == "shop")
        #expect(vite.project?.fullPath == shop.path)
        #expect(vite.project?.cwd.lastPathComponent == "src")
        #expect(vite.displayURL.absoluteString == "http://localhost:5173/")
        #expect(vite.hiddenReason == nil)
        #expect(vite.uptime(at: start.addingTimeInterval(65)) == 65)

        let httpServer = try #require(entries.first { $0.port == 8765 })
        #expect(httpServer.framework.name == "Python http.server")
        #expect(httpServer.hiddenReason == nil)
        #expect(httpServer.project?.displayName == "site")

        let flask = try #require(entries.first { $0.port == 5000 })
        #expect(flask.framework.name == "Flask")
        #expect(flask.hiddenReason == nil)

        let postgres = try #require(entries.first { $0.port == 5432 })
        #expect(postgres.hiddenReason == .ignoredName("postgres"))
        #expect(postgres.project?.fullPath == "/opt/homebrew/var/postgresql@17") // hidden rows skip manifest lookup
        #expect(postgres.bindings.count == 2)

        let forked = try #require(entries.first { $0.port == 8769 })
        #expect(forked.rootPID == 70_020)
        #expect(forked.workerPIDs == [70_021])
        #expect(forked.process == nil) // no details: shown with the lsof name only
        #expect(forked.framework == FrameworkGuess(name: "Python", source: .runtime))

        let probe = await detector.probe(vite)
        #expect(probe.host == "[::1]")
        #expect(prober.recorded.map(\.0) == [5173])
    }

    @Test func turningOffHideRulesNeverMakesSystemListenersStoppable() async throws {
        let home = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: home) }
        func record(_ pid: Int32, _ command: String, _ port: Int) -> ListenerRecord {
            ListenerRecord(pid: pid, ppid: 1, command: command, family: .ipv4, bindAddress: "127.0.0.1", port: port)
        }
        let detector = DefaultServerDetector(
            listenerSource: StubListenerSource(records: [
                record(650, "ControlCenter", 7000), record(919, "HttpToUsbBridge", 50_000),
                record(18_204, "star-mlxd", 8702), record(21_749, "bun", 4173),
            ]),
            inspector: StubInspector(table: [
                650: ProcessDetails(pid: 650, name: "ControlCenter", executablePath: "/System/Library/CoreServices/ControlCenter.app/Contents/MacOS/ControlCenter", cwd: "/"),
                919: ProcessDetails(pid: 919, name: "HttpToUsbBridge", executablePath: "/Library/Printers/Brother/HttpToUsbBridge.app/Contents/MacOS/HttpToUsbBridge", cwd: "/"),
                18_204: ProcessDetails(pid: 18_204, name: "star-mlxd", executablePath: home.path + "/Applications/STAR.app/Contents/Resources/bin/star-mlxd", cwd: home.path),
                21_749: ProcessDetails(pid: 21_749, name: "bun", executablePath: home.path + "/.bun/bin/bun", cwd: home.path),
            ]),
            prober: RecordingProber(),
            homeDirectory: home.path
        )

        let shown = try await detector.scan(config: .none)
        #expect(shown.allSatisfy { !$0.isHidden })
        #expect(shown.filter(\.isStoppable).map(\.port) == [4173])
        #expect(shown.first { $0.port == 7000 }?.protection == .system)
        #expect(shown.first { $0.port == 50_000 }?.protection == .daemon)
        #expect(shown.first { $0.port == 8702 }?.protection == .appHelper)

        let hidden = try await detector.scan(config: .defaults)
        #expect(hidden.filter(\.isHidden).map(\.port) == [7000, 8702, 50_000])
        #expect(hidden.filter(\.isStoppable).map(\.port) == [4173])
    }

    private actor CountingInspector: ProcessInspector {
        var table: [Int32: ProcessDetails]
        var requests: [Int32: Int] = [:]
        var calls = 0
        let misses: [Int32: Set<Int>]

        init(_ processes: [ProcessDetails], misses: [Int32: Set<Int>] = [:]) {
            table = Dictionary(uniqueKeysWithValues: processes.map { ($0.pid, $0) })
            self.misses = misses
        }

        func replace(_ process: ProcessDetails) { table[process.pid] = process }

        func details(for pids: [Int32]) async -> [Int32: ProcessDetails] {
            calls += 1
            var result: [Int32: ProcessDetails] = [:]
            for pid in pids {
                requests[pid, default: 0] += 1
                if misses[pid]?.contains(requests[pid, default: 0]) == true { continue }
                result[pid] = table[pid]
            }
            return result
        }
    }

    private func listeners(_ pids: [Int32]) -> StubListenerSource {
        StubListenerSource(records: pids.enumerated().map { index, pid in
            ListenerRecord(pid: pid, ppid: nil, command: "server", family: .ipv4,
                           bindAddress: "127.0.0.1", port: 3000 + index)
        })
    }

    @Test func idleCheckReadsRootsButDefersUnchangedAncestry() async throws {
        let inspector = CountingInspector([
            ProcessDetails(pid: 10, ppid: 20, name: "node", startTime: Date(timeIntervalSince1970: 50)),
            ProcessDetails(pid: 20, name: "codex"),
        ])
        let detector = DefaultServerDetector(listenerSource: listeners([10]), inspector: inspector,
                                             prober: RecordingProber(), homeDirectory: "/fixture")
        let rows = try await detector.scan(config: .defaults)
        await inspector.replace(ProcessDetails(pid: 20, name: "claude"))
        #expect(try await detector.scanForChanges(config: .defaults, previous: rows) == nil)
        #expect(await inspector.requests == [10: 2, 20: 1])
        let reopened = try await detector.scan(config: .defaults)
        #expect(reopened.first?.agent?.kind == .claudeCode)

        await inspector.replace(ProcessDetails(pid: 10, ppid: 20, name: "node", startTime: Date(timeIntervalSince1970: 60)))
        let replacement = try await detector.scanForChanges(config: .defaults, previous: reopened)
        #expect(replacement?.first?.probeKey != reopened.first?.probeKey)
        #expect(await inspector.requests == [10: 4, 20: 3])
        await inspector.replace(ProcessDetails(pid: 10, name: "postgres"))
        let hidden = try await detector.scanForChanges(config: .defaults, previous: rows)
        #expect(hidden?.first?.isHidden == true)
    }

    @Test func idleCheckDetectsChangedGroupsAndEmptyLists() async throws {
        let detector = DefaultServerDetector(listenerSource: listeners([10]), inspector: StubInspector(table: [:]),
                                             prober: RecordingProber(), homeDirectory: "/fixture")
        let rows = try await detector.scan(config: .defaults)
        #expect(try await detector.scanForChanges(config: .defaults, previous: []) == rows)
        let mutations: [(inout ServerEntry) -> Void] = [
            { $0.port += 1 }, { $0.rootPID += 1 }, { $0.command = "other" },
            { $0.workerPIDs = [11] }, { $0.bindings = [] },
        ]
        for mutate in mutations {
            var old = rows
            mutate(&old[0])
            #expect(try await detector.scanForChanges(config: .defaults, previous: old) == rows)
        }
        let empty = DefaultServerDetector(listenerSource: listeners([]), inspector: StubInspector(table: [:]),
                                          prober: RecordingProber(), homeDirectory: "/fixture")
        #expect(try await empty.scanForChanges(config: .defaults, previous: rows) == [])
        #expect(try await empty.scanForChanges(config: .defaults, previous: []) == nil)
    }

    @Test func sharedCheckoutRefreshesEachScanAndParentsRefreshEachRow() async throws {
        let home = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: home) }
        let repo = home.appending(path: "repo")
        let src = repo.appending(path: "src")
        let head = repo.appending(path: ".git/HEAD")
        let manifest = repo.appending(path: "package.json")
        try FileManager.default.createDirectory(at: head.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: src, withIntermediateDirectories: true)
        try "ref: refs/heads/main".write(to: head, atomically: true, encoding: .utf8)
        try #"{"dependencies":{"vite":"6"}}"#.write(to: manifest, atomically: true, encoding: .utf8)

        let inspector = CountingInspector([
            ProcessDetails(pid: 10, ppid: 20, name: "node", cwd: src.path),
            ProcessDetails(pid: 11, ppid: 20, name: "python", argv: ["python", "-m", "http.server"], cwd: src.path),
            ProcessDetails(pid: 12, ppid: 20, name: "postgres", cwd: src.path),
            ProcessDetails(pid: 13, ppid: 21, name: "node", cwd: home.path),
            ProcessDetails(pid: 20, name: "codex"),
            ProcessDetails(pid: 21, name: "claude"),
        ], misses: [20: [2]]) // Shared parent vanishes before the second sibling.

        let detector = DefaultServerDetector(listenerSource: listeners([10, 11, 12, 13]), inspector: inspector,
                                             prober: RecordingProber(), homeDirectory: home.path)
        let rows = try await detector.scan(config: .defaults)
        #expect(rows.map(\.port) == [3000, 3001, 3002, 3003])
        #expect(rows.prefix(2).map(\.framework.name) == ["Vite", "Python http.server"])
        #expect(rows.map { $0.git?.branch } == ["main", "main", nil, nil])
        #expect(rows.map { $0.agent?.kind } == [.codex, nil, nil, .claudeCode])
        #expect(rows[2].isHidden)
        #expect(rows[2].project?.fullPath == src.path)
        #expect(await inspector.requests[20] == 2)

        try FileManager.default.removeItem(at: manifest)
        try "ref: refs/heads/next".write(to: head, atomically: true, encoding: .utf8)
        await inspector.replace(ProcessDetails(pid: 20, name: "claude"))
        let changed = try await detector.scan(config: .defaults)
        #expect(changed[0].project?.fullPath == src.path)
        #expect(changed[0].git?.branch == "next")
        #expect(changed[0].agent?.kind == .claudeCode)
        #expect(await inspector.requests[20] == 4)
    }

    @Test func missingLauncherIsRetriedAndLivenessUsesEachServerStart() async throws {
        let start = Date(timeIntervalSince1970: 100)
        let servers = [Int32(10), 11, 12, 13].map { pid in
            ProcessDetails(pid: pid, name: "node", startTime: start.addingTimeInterval(pid == 13 ? -5 : 5),
                           agentEnvironment: ["CLAUDECODE": "1", "CLAUDE_PID": "20"])
        }
        let inspector = CountingInspector(servers + [ProcessDetails(pid: 20, name: "claude", startTime: start)],
                                          misses: [20: [2]])
        let detector = DefaultServerDetector(listenerSource: listeners(servers.map(\.pid)), inspector: inspector,
                                             prober: RecordingProber(), homeDirectory: "/fixture")
        let rows = try await detector.scan(config: .defaults)
        #expect(rows.map { $0.agent?.launcherAlive } == [true, false, true, false])
        #expect(await inspector.requests[20] == 4)
    }

    @Test func portQueryPreservesGroupsAndSkipsUnrelatedProcesses() async throws {
        func record(_ pid: Int32, parent: Int32? = nil, port: Int = 3000) -> ListenerRecord {
            ListenerRecord(pid: pid, ppid: parent, command: "server", family: .ipv4,
                           bindAddress: "127.0.0.1", port: port)
        }
        let source = StubListenerSource(records: [
            record(30), record(11, parent: 10), record(20, port: 3001), record(10),
            ListenerRecord(pid: 10, ppid: nil, command: "server", family: .ipv6, bindAddress: "::1", port: 3000),
        ])
        let inspector = CountingInspector([
            ProcessDetails(pid: 10, name: "node"), ProcessDetails(pid: 11, name: "worker"),
            ProcessDetails(pid: 20, name: "node"), ProcessDetails(pid: 30, name: "postgres"),
        ])
        let detector = DefaultServerDetector(listenerSource: source, inspector: inspector,
                                             prober: RecordingProber(), homeDirectory: "/fixture")
        let rules = Mutex(IgnoreConfiguration.defaults)
        let query = ServerQuery(detector: detector, rules: { rules.withLock { $0 } })
        #expect(try await query.entries(.init(port: 4999)).isEmpty)
        #expect(await inspector.calls == 0)

        let rows = try await query.entries(.init(includeHidden: true, port: 3000))
        #expect(await inspector.requests == [10: 1, 11: 1, 30: 1])
        #expect(rows.map(\.rootPID) == [10, 30])
        #expect(rows.first?.workerPIDs == [11])
        #expect(rows.first?.bindings.count == 2)
        let all = try await query.entries(.init(includeHidden: true))
        #expect(all.map(\.rootPID) == [10, 30, 20])
        #expect(rows == all.filter { $0.port == 3000 })
        #expect(try await query.entries(.init(port: 3000)).map(\.rootPID) == [10])
        rules.withLock { $0 = .none }
        #expect(try await query.entries(.init(port: 3000)).map(\.rootPID) == [10, 30])
    }

    @Test func scanErrorsPropagate() async {
        struct Failing: ListenerSource {
            func listeners() async throws -> [ListenerRecord] { throw DetectionError.commandFailed(executable: "lsof", status: 9) }
        }
        let detector = DefaultServerDetector(listenerSource: Failing(), inspector: StubInspector(table: [:]),
                                             prober: RecordingProber(), homeDirectory: "/fixture")
        await #expect(throws: DetectionError.self) { try await detector.scan(config: .defaults) }
        await #expect(throws: DetectionError.self) {
            try await ServerQuery(detector: detector).entries(.init(port: 3000))
        }
    }

    @Test func fakeDetectorServesScenario() async throws {
        let fake = FakeServerDetector()
        let entries = try await fake.scan(config: .defaults)
        #expect(entries == SampleServers.all)
        #expect(entries.map(\.port) == entries.map(\.port).sorted())
        #expect(Set(entries.map(\.id)).count == entries.count)
        #expect(entries.filter(\.isHidden).count == 2)
        #expect(await fake.probe(SampleServers.vite).title == "Shop — Vite + React")
        #expect(fake.scanCount == 1)
        #expect(fake.probedPorts == [5173])

        fake.scenario.scanError = .commandFailed(executable: "lsof", status: 1)
        await #expect(throws: DetectionError.self) { try await fake.scan(config: .none) }
        #expect(fake.lastConfig == IgnoreConfiguration.none)
    }
}
