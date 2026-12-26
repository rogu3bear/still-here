/// The UI's single dependency for discovering and probing servers. Swappable with
/// `FakeServerDetector` for tests and previews.
public protocol ServerDetector: Sendable {
    /// All listeners, sorted by port, each classified as visible or hidden.
    func scan(config: IgnoreConfiguration) async throws -> [ServerEntry]
    /// The same scan restricted to one port, or all listeners when the port is nil.
    func scan(config: IgnoreConfiguration, port: Int?) async throws -> [ServerEntry]
    func probe(_ entry: ServerEntry) async -> ProbeResult
}

public extension ServerDetector {
    func scan(config: IgnoreConfiguration, port: Int?) async throws -> [ServerEntry] {
        let entries = try await scan(config: config)
        guard let port else { return entries }
        return entries.filter { $0.port == port }
    }
}
