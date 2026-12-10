import SwiftUI

struct EmptyState: View {
    let hiddenCount: Int
    let showingHidden: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("No dev servers found")
                .font(.callout.weight(.medium))
            Text("Start a local dev server, then check here again.")
                .font(.caption)
                .foregroundStyle(.secondary)
            if hiddenCount > 0, !showingHidden {
                // Hidden rows include ignored names and database ports, not only system processes.
                Text(hiddenCount == 1
                     ? "1 listener is hidden. Show it in Settings."
                     : "\(hiddenCount) listeners are hidden. Show them in Settings.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
    }
}
