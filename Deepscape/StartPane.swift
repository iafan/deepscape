import SwiftUI

struct StartPane: View {
    var onBrowser: () -> Void
    var onTerminal: () -> Void

    var body: some View {
        PlaceholderPanel {
            TabTypeSelectorPane(
                onBrowser: onBrowser,
                onTerminal: onTerminal
            )
        }
    }
}

#Preview {
    StartPane(
        onBrowser: { print("Browser") },
        onTerminal: { print("Terminal") }
    )
    .preferredColorScheme(.dark)
}
