import SwiftUI

/// The blank tab's Browser / Terminal chooser. It only draws and takes clicks: its host
/// (`NewTabHostView`) holds the tab's keyboard focus and handles its `b` / `t` keys.
struct TabTypeSelectorPane: View {
    var fgColor: Color
    /// Whether the window this chooser belongs to is a privacy (incognito) window. Shows a
    /// marker above the selection buttons; tabs created here share the privacy session.
    var privacyMode: Bool = false
    /// The content region's resolved color scheme, so the privacy marker picks the light or
    /// dark icon variant matching this window/tab's theme (not the OS appearance).
    var colorScheme: ColorScheme = .dark
    var onBrowser: () -> Void
    var onTerminal: () -> Void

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
    PlaceholderPanel(bgColor: Color(white: 0.1)) {
        TabTypeSelectorPane(
            fgColor: .white,
            onBrowser: { print("Browser") },
            onTerminal: { print("Terminal") }
        )
    }
    .preferredColorScheme(.dark)
}
