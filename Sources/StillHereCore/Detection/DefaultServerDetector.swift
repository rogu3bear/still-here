import Foundation

/// Live detector: listeners -> groups by port -> process details -> classification ->
/// manifest, git and agent provenance (visible rows only) -> framework guess. Runs on its
/// own actor, never on main.
public actor DefaultServerDetector: IdleServerDetector {
    private let listenerSource: any ListenerSource
    private let inspector: any ProcessInspector
    private let prober: any HTTPProber
    private let manifests: ManifestReader
    private let homeDirectory: String

    public init(
        listenerSource: any ListenerSource = LsofListenerSource(),
        inspector: any ProcessInspector = LibprocProcessInspector(),
        prober: any HTTPProber = URLSessionHTTPProber(),
        manifests: ManifestReader = ManifestReader(),
        homeDirectory: String = NSHomeDirectory()
    ) {
        self.listenerSource = listenerSource
        self.inspector = inspector
        self.prober = prober
        self.manifests = manifests
        self.homeDirectory = homeDirectory
    }

    private struct DirectoryFacts {
        let project: ProjectLocation
        let manifest: ManifestFacts?
        let git: GitContext?
    }

    public func scan(config: IgnoreConfiguration) async throws -> [ServerEntry] {
        try await scan(config: config, port: nil)
    }

    public func scan(config: IgnoreConfiguration, port: Int?) async throws -> [ServerEntry] {
        let (groups, details) = try await inspect(port: port)
        return await entries(for: groups, details: details, config: config)
    }

    public func scanForChanges(config: IgnoreConfiguration, previous: [ServerEntry]) async throws -> [ServerEntry]? {
        let (groups, details) = try await inspect(port: nil)
        if groups.count == previous.count, zip(groups, previous).allSatisfy({ group, row in
            group.port == row.port && group.rootPID == row.rootPID && group.rootCommand == row.command
                && group.workerPIDs == row.workerPIDs && group.bindings == row.bindings
                && details[group.rootPID] == row.process
        }) {
            return nil
        }
        return await entries(for: groups, details: details, config: config)
    }

    private func inspect(port: Int?) async throws -> ([ListenerGroup], [Int32: ProcessDetails]) {
        let records = try await listenerSource.listeners()
        // Worker trees and bindings are grouped independently on each port.
        let matches = port.map { target in records.filter { $0.port == target } } ?? records
        guard !matches.isEmpty else { return ([], [:]) }
        let groups = ListenerGrouper.group(matches)
        let details = await inspector.details(for: groups.flatMap(\.memberPIDs))
        return (groups, details)
    }

    private func entries(
        for groups: [ListenerGroup], details: [Int32: ProcessDetails], config: IgnoreConfiguration
    ) async -> [ServerEntry] {
        // Snapshot display facts once per exact cwd, only for this invocation.
        var cache: [Data: DirectoryFacts] = [:]
        var entries: [ServerEntry] = []
        entries.reserveCapacity(groups.count)
        for group in groups {
            entries.append(await makeEntry(group, process: details[group.rootPID], config: config, cache: &cache))
        }
        return entries
    }

    public func probe(_ entry: ServerEntry) async -> ProbeResult {
        await prober.probe(port: entry.port, bindings: entry.bindings)
    }

    private func directoryFacts(for cwd: String, cache: inout [Data: DirectoryFacts]) async -> DirectoryFacts {
        // String equality folds canonically equivalent paths that some volumes distinguish.
        let key = Data(cwd.utf8)
        if let facts = cache[key] { return facts }
        var manifest: ManifestFacts?
        if let directory = ManifestLocator.locate(from: cwd, home: homeDirectory) {
            manifest = await manifests.facts(in: directory)
        }
        let url = URL(fileURLWithPath: cwd, isDirectory: true)
        let project = ProjectLocation(cwd: url, projectRoot: manifest?.directory ?? url)
        let git = GitReader.context(for: project.projectRoot.path(percentEncoded: false), home: homeDirectory)
        let facts = DirectoryFacts(project: project, manifest: manifest, git: git)
        cache[key] = facts
        return facts
    }

    private func makeEntry(
        _ group: ListenerGroup, process: ProcessDetails?, config: IgnoreConfiguration, cache: inout [Data: DirectoryFacts]
    ) async -> ServerEntry {
        let hiddenReason = IgnoreClassifier.classify(group, details: process, config: config)
        let cwd = process?.cwd
        var facts: DirectoryFacts?
        var project: ProjectLocation?
        if let cwd, cwd != "/" {
            if hiddenReason == nil {
                facts = await directoryFacts(for: cwd, cache: &cache)
                project = facts?.project
            } else {
                let url = URL(fileURLWithPath: cwd, isDirectory: true)
                project = ProjectLocation(cwd: url, projectRoot: url)
            }
        }
        let framework = FrameworkDetector.guess(FrameworkSignals(
            argv: process?.argv ?? [],
            name: process?.name ?? group.rootCommand,
            executablePath: process?.executablePath,
            cwd: cwd,
            manifest: facts?.manifest
        ))
        var agent: AgentContext?
        if hiddenReason == nil, let process {
            agent = await agentContext(for: process)
        }
        return ServerEntry(
            port: group.port,
            rootPID: group.rootPID,
            workerPIDs: group.workerPIDs,
            bindings: group.bindings,
            command: group.rootCommand,
            process: process,
            project: project,
            framework: framework,
            hiddenReason: hiddenReason,
            protection: IgnoreClassifier.protection(group, details: process),
            git: facts?.git,
            agent: agent
        )
    }

    /// Ancestors are gathered only while no environment marker already names the agent
    /// with a launcher PID; the launcher itself is looked up to tell alive from orphaned.
    private func agentContext(for process: ProcessDetails) async -> AgentContext? {
        let environment = process.agentEnvironment
        // The same condition AgentDetector uses to trust a launcher PID.
        let launcherPID = AgentDetector.fromEnvironment(environment)?.launcherPID
        var known: [Int32: ProcessDetails] = [:]
        if let launcherPID {
            known = await inspector.details(for: [launcherPID])
        }
        var ancestors: [ProcessDetails] = []
        if launcherPID == nil {
            var next = process.ppid
            while let pid = next, pid > 1, ancestors.count < Self.maxAncestors {
                guard let parent = await inspector.details(for: [pid])[pid] else { break }
                ancestors.append(parent)
                next = parent.ppid
            }
        }
        return AgentDetector.detect(
            environment: environment,
            ancestors: ancestors,
            serverStart: process.startTime,
            lookup: { known[$0] }
        )
    }

    static let maxAncestors = 12
}
