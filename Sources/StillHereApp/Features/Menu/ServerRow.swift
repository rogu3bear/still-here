import SwiftUI
import StillHereCore

/// A real button expands details; the separate trailing button opens the server.
struct ServerRow: View {
    let entry: ServerEntry

    @Environment(ServerListModel.self) private var model
    @Environment(\.serverActions) private var actions
    @State private var isExpanded = false
    @State private var isHovering = false

    var body: some View {
        let probe = model.probe(for: entry)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 4) {
                Button { isExpanded.toggle() } label: {
                    summary(probe: probe)
                        .contentShape(.rect)
                }
                    .buttonStyle(.plain)
                    .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
                    .accessibilityHint(isExpanded ? "Hide details and actions" : "Show details and actions")
                    .accessibilityIdentifier("server-details-\(entry.port)-\(entry.rootPID)")
                Button {
                    actions.open(model.url(for: entry))
                } label: {
                    Image(systemName: "arrow.up.forward.square")
                        .frame(width: 26, height: 24)
                        .contentShape(.rect)
                }
                .buttonStyle(.borderless)
                .help("Open \(model.url(for: entry).absoluteString)")
                .accessibilityLabel(Text(verbatim: "Open port \(entry.port) in browser"))
            }
            if let phase = model.stopFlow.phase(for: entry) {
                StopConfirmationBar(entry: entry, phase: phase)
            }
            if isExpanded {
                ServerRowDetails(entry: entry, probe: probe)
                ServerRowActions(entry: entry)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .background(.quaternary.opacity(isHovering || isExpanded ? 0.55 : 0), in: .rect(cornerRadius: 6))
        .padding(.horizontal, 6)
        .onHover { isHovering = $0 }
    }

    private func summary(probe: ProbeResult?) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 10, height: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(verbatim: "localhost:\(entry.port)")
                        .font(.callout.monospacedDigit().weight(.semibold))
                        .fixedSize(horizontal: true, vertical: false)
                    FrameworkBadge(guess: model.framework(for: entry))
                    Spacer(minLength: 2)
                    StatusPill(probe: probe, hiddenReason: entry.hiddenReason)
                }
                Text(subtitle(probe: probe))
                    .font(.caption)
                    .foregroundStyle(MenuTone.detail)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if entry.agent?.isOrphaned == true {
                    Label("Agent session ended", systemImage: "clock.badge.exclamationmark")
                        .font(.caption)
                        .foregroundStyle(MenuTone.detail)
                        .help("The server still runs; the session that started it has ended.")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func subtitle(probe: ProbeResult?) -> String {
        let project = entry.project?.displayName ?? entry.processName
        if let title = probe?.title, !title.isEmpty, title != project {
            return "\(project) · \(title)"
        }
        if let git = entry.git { return "\(project) · \(git.headDescription)" }
        return project
    }
}
