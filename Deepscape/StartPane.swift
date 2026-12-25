import SwiftUI

struct StartPane: View {
    var bgColor: Color
    var fgColor: Color
    var privacyMode: Bool = false
    var appSearch: AppSearchModel
    var onBrowser: () -> Void
    var onTerminal: () -> Void
    var onOpenApp: (String) -> Void
    var onCancelSearch: () -> Void

    var body: some View {
        PlaceholderPanel(bgColor: bgColor) {
            TabTypeSelectorPane(
                bgColor: bgColor,
                fgColor: fgColor,
                privacyMode: privacyMode,
                appSearch: appSearch,
                onBrowser: onBrowser,
                onTerminal: onTerminal,
                onOpenApp: onOpenApp,
                onCancelSearch: onCancelSearch
            )
        }
    }
}

#Preview {
    let search = AppSearchModel { ["calendar", "file-browser", "live-wallpapers", "notes"] }
    StartPane(
        bgColor: Color(white: 0.1),
        fgColor: .white,
        privacyMode: true,
        appSearch: search,
        onBrowser: { print("Browser") },
        onTerminal: { print("Terminal") },
        onOpenApp: { print($0) },
        onCancelSearch: { search.close() }
    )
    .preferredColorScheme(.dark)
}
