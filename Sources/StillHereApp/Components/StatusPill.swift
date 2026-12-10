import SwiftUI
import StillHereCore

/// HTTP status (or the hidden reason) at the trailing edge of a row.
struct StatusPill: View {
    let probe: ProbeResult?
    let hiddenReason: HiddenReason?

    var body: some View {
        if let hiddenReason {
            statusText("Hidden", explanation: hiddenReason.label)
        } else if let probe {
            if let status = probe.status {
                let reason = status == 200 ? "OK" : HTTPURLResponse.localizedString(forStatusCode: status)
                statusText("\(status)", explanation: "HTTP \(status) \(reason) at the root URL")
            } else if probe.failure != nil {
                statusText("No HTTP", explanation: "No HTTP response at the root URL")
            }
        }
    }

    private func statusText(_ text: String, explanation: String) -> some View {
        Text(text)
            .font(.caption.monospacedDigit())
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(MenuTone.detail)
            .accessibilityLabel(explanation)
            .help(explanation)
    }
}
