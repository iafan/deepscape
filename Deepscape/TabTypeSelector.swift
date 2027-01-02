import SwiftUI

/// The blank tab's selector: Browser, Terminal, or an app or reusable layout found by name. It only
/// draws and takes clicks: its host (`NewTabHostView`) holds the tab's keyboard focus and handles its
/// `b` / `t` / `a` / `l` keys, except while the search is open, when its field has the focus.
/// It fills the space it's offered and sizes itself to it (`TabTypeSelectorMetrics`).
struct TabTypeSelector: View {
    var bgColor: Color
    var fgColor: Color
    /// Whether the window this selector belongs to is a privacy (incognito) window. Shows a
    /// marker above the selection buttons; tabs created here share the privacy session.
    var privacyMode: Bool = false
    @ObservedObject var search: NewTabSearchModel
    var onBrowser: () -> Void
    var onTerminal: () -> Void
    var onPick: (NewTabSearchModel.Kind, String) -> Void
    var onCancelSearch: () -> Void

    var body: some View {
        PlaceholderPanel(bgColor: bgColor) {
            GeometryReader { geometry in
                let metrics = TabTypeSelectorMetrics(size: geometry.size, privacyMode: privacyMode)
                VStack(spacing: metrics.scale.badgeSpacing) {
                    if metrics.privacyBadge != .hidden {
                        privacyBadge(metrics)
                    }
                    selector(metrics)
                }
                .frame(width: geometry.size.width, height: geometry.size.height)
            }
        }
    }

    /// The buttons, or the search in their place: they fade out as its field fades in,
    /// and fade back in when it closes.
    private func selector(_ metrics: TabTypeSelectorMetrics) -> some View {
        ZStack {
            // Hidden rather than removed, so the selector keeps its size and the privacy badge
            // above stays put.
            kindButtons(metrics)
                .opacity(search.isOpen ? 0 : 1)
                .allowsHitTesting(!search.isOpen)
                .accessibilityHidden(search.isOpen)
            if search.isOpen {
                NewTabSearchField(model: search, fg: fgColor, bg: bgColor,
                                  onPick: onPick, onCancel: onCancelSearch)
                    .frame(width: metrics.searchWidth)
                    // Above the buttons' center, leaving room for the dropdown below.
                    .offset(y: -metrics.searchRise)
                    // Removed at once: a field lingering to fade out would keep its dropdown
                    // on screen after the search has closed.
                    .transition(.asymmetric(insertion: .opacity, removal: .identity))
            }
        }
        .animation(.easeOut(duration: NewTabSearchField.fadeIn), value: search.isOpen)
    }

    private func kindButtons(_ metrics: TabTypeSelectorMetrics) -> some View {
        let iconSize = metrics.scale.iconSize
        return HStack(spacing: metrics.buttonGap) {
            button(label: "Browser", shortcut: "B", metrics: metrics, action: onBrowser) {
                let globeSize = iconSize * 0.8
                ZStack {
                    Image(systemName: "rectangle")
                        .font(.system(size: iconSize, weight: .light))
                    Image(systemName: "globe")
                        .font(.system(size: globeSize, weight: .light))
                        .offset(y: globeSize * 0.3)
                        .frame(width: globeSize, height: globeSize)
                        .clipped()
                }
            }
            button(label: "Terminal", shortcut: "T", metrics: metrics, action: onTerminal) {
                Image(systemName: "terminal")
                    .font(.system(size: iconSize, weight: .light))
            }
            button(label: "App", shortcut: "A", metrics: metrics, action: { search.open(.app) }) {
                AppGlyph(size: iconSize, weight: .light)
            }
            button(label: "Layout", shortcut: "L", metrics: metrics, action: { search.open(.layout) }) {
                Image(systemName: "rectangle.3.group")
                    .font(.system(size: iconSize * 0.85, weight: .light))
            }
        }
    }

    /// The "You are in privacy mode." marker shown above the selection buttons in a
    /// privacy (incognito) window.
    private func privacyBadge(_ metrics: TabTypeSelectorMetrics) -> some View {
        VStack(spacing: metrics.scale.badgeTextSpacing) {
            Image("PrivacyMode")
                .renderingMode(.template)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: metrics.scale.badgeIconSize, height: metrics.scale.badgeIconSize)
            if metrics.privacyBadge == .iconAndText {
                Text("You are in privacy mode.")
                    .font(.system(size: 13, weight: .medium))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("You are in privacy mode.")
        .foregroundStyle(fgColor.opacity(0.5))
    }

    private func button<Icon: View>(label: String, shortcut: String, metrics: TabTypeSelectorMetrics,
                                    action: @escaping () -> Void, @ViewBuilder icon: () -> Icon) -> some View {
        let scale = metrics.scale
        return Button(action: action) {
            VStack(spacing: scale.buttonSpacing) {
                icon()
                    .frame(height: scale.iconSize)
                if scale.showsLabels {
                    Text(label)
                        .font(.system(size: scale.labelFontSize, weight: .light))
                        .lineLimit(1)
                }
                Text(shortcut)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .frame(width: 20, height: 18)
                    .background(
                        RoundedRectangle(cornerRadius: 4)
                            .fill(fgColor.opacity(0.06))
                    )
            }
            .foregroundStyle(fgColor.opacity(0.2))
            .frame(width: metrics.buttonWidth, height: scale.buttonHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .tooltip(scale.showsLabels ? nil : label)
    }
}

#Preview("Regular window") {
    let search = NewTabSearchModel { $0 == .app ? ["calendar", "file-browser", "notes"] : ["Website"] }
    TabTypeSelector(
        bgColor: Color(white: 0.1),
        fgColor: .white,
        search: search,
        onBrowser: { print("Browser") },
        onTerminal: { print("Terminal") },
        onPick: { print($0, $1) },
        onCancelSearch: { search.close() }
    )
    .preferredColorScheme(.dark)
}

#Preview("Privacy window") {
    let search = NewTabSearchModel { $0 == .app ? ["calendar", "file-browser", "notes"] : ["Website"] }
    TabTypeSelector(
        bgColor: Color(white: 0.1),
        fgColor: .white,
        privacyMode: true,
        search: search,
        onBrowser: { print("Browser") },
        onTerminal: { print("Terminal") },
        onPick: { print($0, $1) },
        onCancelSearch: { search.close() }
    )
    .preferredColorScheme(.dark)
}
