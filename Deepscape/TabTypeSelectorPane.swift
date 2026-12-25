import SwiftUI

/// The blank tab's chooser: Browser, Terminal, or an app found by name. It only draws and takes
/// clicks: its host (`NewTabHostView`) holds the tab's keyboard focus and handles its `b` / `t`
/// / `a` keys, except while the app search is open, when the search's field has the focus.
struct TabTypeSelectorPane: View {
    var bgColor: Color
    var fgColor: Color
    /// Whether the window this chooser belongs to is a privacy (incognito) window. Shows a
    /// marker above the selection buttons; tabs created here share the privacy session.
    var privacyMode: Bool = false
    @ObservedObject var appSearch: AppSearchModel
    var onBrowser: () -> Void
    var onTerminal: () -> Void
    var onOpenApp: (String) -> Void
    var onCancelSearch: () -> Void

    var body: some View {
        VStack(spacing: 52) {
            if privacyMode {
                privacyBadge
            }
            chooser
        }
    }

    /// The buttons, or the app search in their place: they fade out as its field fades in,
    /// and fade back in when it closes.
    private var chooser: some View {
        ZStack {
            // Hidden rather than removed, so the chooser keeps its size and the privacy badge
            // above stays put.
            kindButtons
                .opacity(appSearch.isOpen ? 0 : 1)
                .allowsHitTesting(!appSearch.isOpen)
                .accessibilityHidden(appSearch.isOpen)
            if appSearch.isOpen {
                AppSearchField(model: appSearch, fg: fgColor, bg: bgColor,
                               onOpenApp: onOpenApp, onCancel: onCancelSearch)
                    .frame(width: 280)
                    // Above the buttons' center, leaving room for the dropdown below.
                    .offset(y: -60)
                    // Removed at once: a field lingering to fade out would keep its dropdown
                    // on screen after the search has closed.
                    .transition(.asymmetric(insertion: .opacity, removal: .identity))
            }
        }
        .animation(.easeOut(duration: AppSearchField.fadeIn), value: appSearch.isOpen)
    }

    private var kindButtons: some View {
        HStack(spacing: 32) {
            button(label: "Browser", shortcut: "B", action: onBrowser) {
                let globeSize: CGFloat = 36 * 0.8
                ZStack {
                    Image(systemName: "rectangle")
                        .font(.system(size: 36, weight: .light))
                    Image(systemName: "globe")
                        .font(.system(size: globeSize, weight: .light))
                        .offset(y: globeSize * 0.3)
                        .frame(width: globeSize, height: globeSize)
                        .clipped()
                }
            }
            button(label: "Terminal", shortcut: "T", action: onTerminal) {
                Image(systemName: "terminal")
                    .font(.system(size: 36, weight: .light))
            }
            button(label: "App", shortcut: "A", action: { appSearch.open() }) {
                Image(systemName: "puzzlepiece")
                    .font(.system(size: 36, weight: .light))
            }
        }
    }

    /// The "You are in privacy mode." marker shown above the selection buttons in a
    /// privacy (incognito) window.
    private var privacyBadge: some View {
        VStack(spacing: 12) {
            Image("PrivacyMode")
                .renderingMode(.template)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 80, height: 80)
            Text("You are in privacy mode.")
                .font(.system(size: 13, weight: .medium))
        }
        .foregroundStyle(fgColor.opacity(0.5))
    }

    private func button<Icon: View>(label: String, shortcut: String, action: @escaping () -> Void, @ViewBuilder icon: () -> Icon) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                icon()
                    .frame(height: 36)
                Text(label)
                    .font(.system(size: 14, weight: .light))
                Text(shortcut)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .frame(width: 20, height: 18)
                    .background(
                        RoundedRectangle(cornerRadius: 4)
                            .fill(fgColor.opacity(0.06))
                    )
            }
            .foregroundStyle(fgColor.opacity(0.2))
            .frame(width: 100, height: 100)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

#Preview {
    let search = AppSearchModel { ["calendar", "file-browser", "live-wallpapers", "notes"] }
    PlaceholderPanel(bgColor: Color(white: 0.1)) {
        TabTypeSelectorPane(
            bgColor: Color(white: 0.1),
            fgColor: .white,
            appSearch: search,
            onBrowser: { print("Browser") },
            onTerminal: { print("Terminal") },
            onOpenApp: { print($0) },
            onCancelSearch: { search.close() }
        )
    }
    .preferredColorScheme(.dark)
}
