import SwiftUI

struct StartPane: View {
    var bgColor: Color
    var fgColor: Color
    var isActive: Bool = true
    var onBrowser: () -> Void
    var onTerminal: () -> Void
    var onLoadLayout: () -> Void = {}
    var onPasteLayout: () -> Void = {}

    var body: some View {
        PlaceholderPanel(bgColor: bgColor) {
            TabTypeSelectorPane(
                fgColor: fgColor,
                isActive: isActive,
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
        onBrowser: { print("Browser") },
        onTerminal: { print("Terminal") }
    )
    .preferredColorScheme(.dark)
}
