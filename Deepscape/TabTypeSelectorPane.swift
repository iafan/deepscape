import SwiftUI

struct TabTypeSelectorPane: View {
    var onBrowser: () -> Void
    var onTerminal: () -> Void

    var body: some View {
        HStack(spacing: 32) {
            button(icon: "globe", label: "Browser", action: onBrowser)
            button(icon: "terminal", label: "Terminal", action: onTerminal)
        }
    }

    private func button(icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 36, weight: .light))
                Text(label)
                    .font(.system(size: 14, weight: .light))
            }
            .foregroundStyle(.white.opacity(0.2))
            .frame(width: 100, height: 80)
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
