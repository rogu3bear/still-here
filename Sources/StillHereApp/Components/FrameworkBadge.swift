import SwiftUI
import StillHereCore

/// Secondary metadata; framework detection isn't a status or an alert.
struct FrameworkBadge: View {
    let guess: FrameworkGuess

    var body: some View {
        Text(guess.name)
            .font(.caption)
            .lineLimit(1)
            .foregroundStyle(MenuTone.detail)
            .help(helpText)
    }

    private var helpText: String {
        switch guess.source {
        case .argv: "Detected from the command line"
        case .manifest: "Detected from the project manifest"
        case .header: "Detected from HTTP response headers"
        case .runtime: "Runtime only; no framework detected"
        }
    }
}
