import SwiftUI

struct StartPane: View {
    var bgColor: Color
    var fgColor: Color
    var isActive: Bool = true
    var privacyMode: Bool = false
    var colorScheme: ColorScheme = .dark
    var onBrowser: () -> Void
    var onTerminal: () -> Void
    var onLoadLayout: () -> Void = {}
    var onPasteLayout: () -> Void = {}

    var body: some View {
        PlaceholderPanel(bgColor: bgColor) {
            TabTypeSelectorPane(
                fgColor: fgColor,
                isActive: isActive,
                privacyMode: privacyMode,
                colorScheme: colorScheme,
                onBrowser: onBrowser,
                onTerminal: onTerminal,
                onLoadLayout: onLoadLayout,
                onPasteLayout: onPasteLayout
            )
        }
    }
}

#Preview {
    StartPane(
        bgColor: Color(white: 0.1),
        fgColor: .white,
        privacyMode: true,
        onBrowser: { print("Browser") },
        onTerminal: { print("Terminal") }
    )
    .preferredColorScheme(.dark)
}
