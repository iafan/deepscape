import SwiftUI

struct TabTypeSelectorPane: View {
    var onBrowser: () -> Void
    var onTerminal: () -> Void

    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 32) {
            button(icon: "globe", label: "Browser", shortcut: "B", action: onBrowser)
            button(icon: "terminal", label: "Terminal", shortcut: "T", action: onTerminal)
        }
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .onKeyPress("b") { onBrowser(); return .handled }
        .onKeyPress("t") { onTerminal(); return .handled }
        .onAppear { isFocused = true }
    }

    private func button(icon: String, label: String, shortcut: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 36, weight: .light))
                Text(label)
                    .font(.system(size: 14, weight: .light))
                Text(shortcut)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .frame(width: 20, height: 18)
                    .background(
                        RoundedRectangle(cornerRadius: 4)
                            .fill(.white.opacity(0.06))
                    )
            }
            .foregroundStyle(.white.opacity(0.2))
            .frame(width: 100, height: 100)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

#Preview {
    PlaceholderPanel {
        TabTypeSelectorPane(
            onBrowser: { print("Browser") },
            onTerminal: { print("Terminal") }
        )
    }
    .preferredColorScheme(.dark)
}
