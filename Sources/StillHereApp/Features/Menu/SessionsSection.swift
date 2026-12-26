import SwiftUI
import StillHereCore

/// A compact warning keeps shared checkouts visible without opening a second list by default.
struct SessionsSection: View {
    @Environment(ServerListModel.self) private var model
    @State private var isExpanded = false

    var body: some View {
        let overview = model.sessionOverview
        let ordered = overview.displayOrder
        if !ordered.isEmpty {
            DisclosureGroup(isExpanded: $isExpanded) {
                let index = SessionServerIndex(model.servers)
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(ordered, id: \.session.pid) { item in
                        SessionRow(
                            session: item.session,
                            partners: overview.collisionPartners(of: item.session),
                            serverCount: index.count(for: item.session)
                        )
                        .padding(.leading, CGFloat(min(item.depth, 3)) * 14)
                    }
                }
                .padding(.vertical, 4)
            } label: {
                HStack(spacing: 6) {
                    let count = ordered.count
                    Text(count == 1 ? "1 agent session" : "\(count) agent sessions")
                        .font(.callout.weight(.medium))
                    if model.collisionCount > 0 {
                        Spacer(minLength: 6)
                        let overlaps = model.collisionCount
                        Label(overlaps == 1 ? "1 shared checkout" : "\(overlaps) shared checkouts",
                              systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(MenuTone.detail)
                            .fixedSize(horizontal: true, vertical: false)
                            .help("Independent writing sessions share a checkout. Their edits can overlap.")
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .accessibilityIdentifier("agent-sessions")
            Divider()
        }
    }
}

struct SessionRow: View {
    let session: AgentSession
    let partners: [Int32]
    let serverCount: Int

    @Environment(ServerListModel.self) private var model

    var body: some View {
        let colliding = !partners.isEmpty
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 6) {
                Image(systemName: colliding ? "exclamationmark.triangle.fill" : session.role.isWriter ? "sparkles" : "eye")
                    .foregroundStyle(.secondary)
                    .imageScale(.small)
                Text(session.kind.displayName).font(.callout.weight(.medium))
                Text(checkoutText).font(.callout).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                Text(UptimeFormatter.string(from: model.now().timeIntervalSince(session.startTime)))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 0) {
                    Text(branchText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text(" · " + detailText)
                        .fixedSize(horizontal: true, vertical: false)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(branchText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text(detailText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .font(.caption)
            .foregroundStyle(MenuTone.detail)
            .padding(.leading, 20)
        }
        .padding(.horizontal, 2)
        .padding(.vertical, 3)
        .help(helpText)
        .accessibilityElement(children: .combine)
    }

    private var checkoutText: String {
        session.checkouts.map { URL(fileURLWithPath: $0.checkoutRoot).lastPathComponent }.joined(separator: ", ")
    }

    private var branchText: String {
        session.checkouts.map(\.headDescription).joined(separator: ", ")
    }

    private var detailText: String {
        var parts: [String] = []
        if case .reviewer(let reason) = session.role {
            parts.append("reviewing (\(reason))")
        } else if !partners.isEmpty {
            parts.append("shared with PID " + partners.map(String.init).joined(separator: ", "))
        } else if let parent = session.parentSessionPID {
            parts.append("worker of PID \(parent)")
        } else {
            parts.append("PID \(session.pid)")
        }
        if serverCount > 0 { parts.append(serverCount == 1 ? "1 server" : "\(serverCount) servers") }
        return parts.joined(separator: " · ")
    }

    private var helpText: String {
        let paths = session.checkouts.map(\.checkoutRoot).joined(separator: "\n")
        guard !partners.isEmpty else { return paths }
        return paths + "\nAnother independent agent session is working in this checkout; their edits can collide."
    }
}
