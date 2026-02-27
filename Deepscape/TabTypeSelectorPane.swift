import SwiftUI

struct TabTypeSelectorPane: View {
    var onBrowser: () -> Void
    var onTerminal: () -> Void

    @State private var keyMonitor: Any?

    var body: some View {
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
        .onAppear {
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                guard event.modifierFlags.intersection(.deviceIndependentFlagsMask) == [] else { return event }
                switch event.charactersIgnoringModifiers?.lowercased() {
                case "b": onBrowser(); return nil
                case "t": onTerminal(); return nil
                default: return event
                }
            }
        }
        .onDisappear {
            if let monitor = keyMonitor {
                NSEvent.removeMonitor(monitor)
                keyMonitor = nil
            }
        }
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
