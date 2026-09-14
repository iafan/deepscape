import SwiftUI

struct TabTypeSelectorPane: View {
    var fgColor: Color
    /// Whether this chooser's pane is the window's active pane. Drives keyboard focus
    /// so `b`/`t` work after the pane is (re)activated by a click, not only on first
    /// appearance.
    var isActive: Bool = true
    /// Whether the window this chooser belongs to is a privacy (incognito) window. Shows a
    /// marker above the selection buttons; tabs created here share the privacy session.
    var privacyMode: Bool = false
    /// The content region's resolved color scheme, so the privacy marker picks the light or
    /// dark icon variant matching this window/tab's theme (not the OS appearance).
    var colorScheme: ColorScheme = .dark
    var onBrowser: () -> Void
    var onTerminal: () -> Void
    var onLoadLayout: () -> Void = {}
    var onPasteLayout: () -> Void = {}

    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(spacing: 52) {
            if privacyMode {
                privacyBadge
            }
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
            }
        }
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .onKeyPress("b") { onBrowser(); return .handled }
        .onKeyPress("t") { onTerminal(); return .handled }
        // Cmd+O loads a saved layout into this blank tab; Cmd+V pastes one.
        .onKeyPress(phases: .down) { press in
            guard press.modifiers.contains(.command) else { return .ignored }
            switch press.key {
            case KeyEquivalent("o"): onLoadLayout(); return .handled
            case KeyEquivalent("v"): onPasteLayout(); return .handled
            default: return .ignored
            }
        }
        .background(FocusGrabber(isFocused: $isFocused, isEnabled: isActive))
        // Re-grab focus when this pane becomes active (e.g. clicked after another pane
        // had keyboard focus). FocusGrabber alone only fires on first attach.
        .onChange(of: isActive) { _, active in
            if active { isFocused = true }
        }
    }

    /// The "You are in privacy mode." marker shown above the selection buttons in a
    /// privacy (incognito) window.
    private var privacyBadge: some View {
        VStack(spacing: 12) {
            Image("PrivacyMode")
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 80, height: 80)
                // Resolve the asset's light/dark variant from the content theme, not the
                // window's OS appearance (this overlay isn't wrapped in `.themed`).
                .environment(\.colorScheme, colorScheme)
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
    PlaceholderPanel(bgColor: Color(white: 0.1)) {
        TabTypeSelectorPane(
            fgColor: .white,
            onBrowser: { print("Browser") },
            onTerminal: { print("Terminal") }
        )
    }
    .preferredColorScheme(.dark)
}
