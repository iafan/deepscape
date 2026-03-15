import SwiftUI

struct StartPane: View {
    var bgColor: Color
    var fgColor: Color
    var onBrowser: () -> Void
    var onTerminal: () -> Void

    var body: some View {
        PlaceholderPanel(bgColor: bgColor) {
            TabTypeSelectorPane(
                fgColor: fgColor,
                onBrowser: onBrowser,
                onTerminal: onTerminal
            )
        }
    }
}

#Preview {
    StartPane(
        bgColor: Color(white: 0.1),
        fgColor: .white,
        onBrowser: { print("Browser") },
        onTerminal: { print("Terminal") }
    )
    .preferredColorScheme(.dark)
}
