import SwiftUI

struct AboutView: View {
    @Environment(\.openURL) var openURL

    private var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "–"
    }

    private var build: String {
        BuildInfo.commitCount
    }

    private var commitSHA: String {
        BuildInfo.commitSHA
    }

    private var commitDate: String {
        BuildInfo.commitDate
    }

    var body: some View {
        VStack(spacing: 0) {
            // App icon
            Image(nsImage: NSApp.applicationIconImage ?? NSImage())
                .resizable()
                .frame(width: 96, height: 96)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .padding(.bottom, 16)

            // App name
            Text("Deepscape")
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(.white)
                .padding(.bottom, 4)

            // Version
            VStack(spacing: 2) {
                Text("Version \(version) (\(build))")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.5))
                if !commitSHA.isEmpty {
                    Text("\(commitSHA)\(commitDate.isEmpty ? "" : " @ \(commitDate)")")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.35))
                }
            }
            .textSelection(.enabled)
            .padding(.bottom, 20)

            // Description
            Text("Combine browser windows, terminals, and apps into composable agentic productivity environments.")
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.7))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .lineSpacing(2)
                .padding(.bottom, 20)

            // Website link
            Button("Visit Website") {
                if let url = URL(string: "https://deepscape.app") {
                    openURL(url)
                }
            }
            .buttonStyle(.link)
            .font(.system(size: 12))
            .padding(.bottom, 20)

            // Copyright
            Text("Copyright © 2026 ITTYLab.\nAll rights reserved.")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.4))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            // libghostty
            if !BuildInfo.ghosttySHA.isEmpty {
                Divider()
                    .background(.white.opacity(0.15))
                    .padding(.top, 16)
                    .padding(.bottom, 12)
                VStack(spacing: 2) {
                    Text("libghostty\(BuildInfo.ghosttyVersion.isEmpty ? "" : " \(BuildInfo.ghosttyVersion)")")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.5))
                    Text("\(BuildInfo.ghosttySHA)\(BuildInfo.ghosttyDate.isEmpty ? "" : " @ \(BuildInfo.ghosttyDate)")")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.35))
                    Text("© 2024 Mitchell Hashimoto, Ghostty contributors")
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.25))
                }
                .textSelection(.enabled)
            }
        }
        .padding(.horizontal, 40)
        .padding(.top, 32)
        .padding(.bottom, 28)
        .frame(width: 320)
        .background(Color(white: 0.15))
        .preferredColorScheme(.dark)
    }
}

#Preview {
    AboutView()
}

class AboutWindowController: NSWindowController {
    static let shared = AboutWindowController()

    private init() {
        let window = NSWindow(
            contentRect: .zero,
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: true
        )
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.backgroundColor = NSColor(white: 0.15, alpha: 1)
        window.appearance = NSAppearance(named: .darkAqua)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: AboutView())
        window.setContentSize(window.contentView!.fittingSize)

        super.init(window: window)
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    func show() {
        window?.center()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // Escape to close
    @objc func cancel(_ sender: Any?) {
        window?.close()
    }
}
