import SwiftUI

/// Server count, refresh control and the last scan error.
struct MenuHeader: View {
    @Environment(ServerListModel.self) private var model
    @Environment(SettingsStore.self) private var settings

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    if !context.isEmpty {
                        Text(context.joined(separator: " · "))
                            .font(.caption)
                            .foregroundStyle(MenuTone.detail)
                    }
                }
                Spacer()
                Button {
                    Task { await model.refresh(.manual) }
                } label: {
                    ZStack {
                        Image(systemName: "arrow.clockwise")
                            .opacity(model.isRefreshing ? 0 : 1)
                        if model.isRefreshing { ProgressView().controlSize(.mini) }
                    }
                    .frame(width: 26, height: 24)
                    .contentShape(.rect)
                }
                .buttonStyle(.borderless)
                .disabled(model.isRefreshing)
                .keyboardShortcut("r")
                .help("Refresh now (⌘R)")
                .accessibilityLabel("Refresh")
                .accessibilityValue(model.isRefreshing ? "In progress" : "")
            }
            if let error = model.lastError {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.lastRefreshed == nil ? "Scan failed. Try Refresh." : "Refresh failed. Showing the last scan.")
                            .fontWeight(.medium)
                        Text(error).foregroundStyle(MenuTone.detail)
                    }
                } icon: {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                }
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var title: String {
        if model.lastRefreshed == nil { return "Dev servers" }
        let count = model.visibleCount
        let servers = count == 1 ? "1 dev server" : "\(count) dev servers"
        return model.metadataDeferred ? "\(servers) · Cached details" : servers
    }

    private var context: [String] {
        var items: [String] = []
        if !model.metadataDeferred, model.orphanCount > 0 {
            items.append(model.orphanCount == 1 ? "1 server from an ended session" : "\(model.orphanCount) servers from ended sessions")
        }
        if !settings.showHiddenServers, !model.hiddenServers.isEmpty {
            items.append("\(model.hiddenServers.count) hidden")
        }
        return items
    }
}
