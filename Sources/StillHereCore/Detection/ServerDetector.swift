/// The UI's single dependency for discovering and probing servers. Swappable with
/// `FakeServerDetector` for tests and previews.
public protocol ServerDetector: Sendable {
    /// All listeners, sorted by port, each classified as visible or hidden.
    func scan(config: IgnoreConfiguration) async throws -> [ServerEntry]
    /// The same scan restricted to one port, or all listeners when the port is nil.
    func scan(config: IgnoreConfiguration, port: Int?) async throws -> [ServerEntry]
    func probe(_ entry: ServerEntry) async -> ProbeResult
}

/// A closed panel needs only a current count. Pass the last successful rows under
/// the same rules. Nil means their listener and root process inputs are unchanged,
/// not that the project or launcher metadata is fresh enough to display.
public protocol IdleServerDetector: ServerDetector {
    func scanForChanges(config: IgnoreConfiguration, previous: [ServerEntry]) async throws -> [ServerEntry]?
}

public extension ServerDetector {
    func scan(config: IgnoreConfiguration, port: Int?) async throws -> [ServerEntry] {
        let entries = try await scan(config: config)
        guard let port else { return entries }
        return entries.filter { $0.port == port }
    }
}
