import Foundation
import Testing
@testable import StillHereCore

@Suite struct SessionServerIndexTests {
    @Test func batchMatchesIndividualOwnershipAndReports() {
        let now = SampleServers.referenceDate
        let start = now.addingTimeInterval(-60)
        let shared = [GitContext(checkoutRoot: "/z"), GitContext(checkoutRoot: "/a")]
        let sessions = [
            AgentSession(pid: 20, kind: .codex, startTime: start, checkouts: shared + [shared[0]], memberPIDs: [21, 99]),
            AgentSession(pid: 10, kind: .claudeCode, startTime: start, checkouts: shared, memberPIDs: [11, 99]),
            AgentSession(pid: 30, kind: .codex, startTime: start)
        ]
        let overview = SessionOverview(sessions: sessions, now: now)
        func row(_ root: Int32, _ port: Int, launcher: Int32? = nil) -> ServerEntry {
            var entry = SampleServers.vite
            entry.rootPID = root
            entry.port = port
            entry.agent = launcher.map { AgentContext(kind: .codex, evidence: .environment, launcherPID: $0) }
            return entry
        }
        var hidden = row(21, 8000, launcher: 20)
        hidden.hiddenReason = .system
        let entries = [
            hidden, row(20, 8000), row(11, 7000, launcher: 20), row(99, 9000),
            row(40, 4000, launcher: 30), row(50, 5000), row(60, 6000, launcher: 10)
        ]

        for servers in [entries, Array(entries.reversed()), []] {
            let index = SessionServerIndex(servers)
            for session in sessions {
                #expect(index.count(for: session) == servers.filter(session.owns).count)
            }
            for includeIdle in [true, false] {
                let expected = sessions.filter { includeIdle || !$0.isIdle }.map {
                    SessionReport(session: $0, servers: servers, collisions: overview.collisions, now: now)
                }
                #expect(overview.reports(servers: servers, includeIdle: includeIdle, now: now) == expected)
            }
        }
    }

    @Test func changingOnlyMembersChangesCounts() {
        var session = AgentSession(pid: 1, kind: .codex, startTime: SampleServers.referenceDate)
        let index = SessionServerIndex([SampleServers.vite])
        #expect(index.count(for: session) == 0)
        session.memberPIDs.insert(SampleServers.vite.rootPID)
        #expect(index.count(for: session) == 1)
    }
}
