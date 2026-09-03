import SwiftUI

struct AboutView: View {
    @Environment(\.openURL) var openURL

    let bgColor: Color
    let fgColor: Color
    let secondaryFgColor: Color
    let linkColor: Color

    private var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "–"
    }

    private var build: String {
        BuildInfo.commitCount
    }

    private var commitSHA: String {
        BuildInfo.commitSHA
    }

    private var buildTime: String {
        BuildInfo.buildTime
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
                .foregroundStyle(fgColor)
                .padding(.bottom, 4)

            // Version
            VStack(spacing: 2) {
                Text("Version \(version) (\(build))")
                    .font(.system(size: 12))
                    .foregroundStyle(secondaryFgColor)
                if !commitSHA.isEmpty {
                    Text("\(commitSHA)\(buildTime.isEmpty ? "" : " @ \(buildTime)")")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(secondaryFgColor.opacity(0.7))
                    if BuildInfo.isDirty {
                        Text("Includes uncommitted changes")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(secondaryFgColor.opacity(0.7))
                    }
                }
            }
            .textSelection(.enabled)
            .padding(.bottom, 20)

            // Description
            Text("Combine browser windows, terminals, and apps into composable agentic productivity environments.")
                .font(.system(size: 12))
                .foregroundStyle(fgColor.opacity(0.7))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .lineSpacing(2)
                .padding(.bottom, 20)

            // Website link
            Button {
                if let url = URL(string: "https://deepscape.app") {
                    openURL(url)
                }
            } label: {
                Text("Visit Website")
                    .font(.system(size: 12))
                    .foregroundStyle(linkColor)
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                if hovering { NSCursor.pointingHand.push() } else { NSCursor.pop() }
            }
            .padding(.bottom, 20)

            // Copyright
            Text("Copyright © 2026 ITTYLab.\nAll rights reserved.")
                .font(.system(size: 11))
                .foregroundStyle(secondaryFgColor)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            // libghostty
            if !BuildInfo.ghosttySHA.isEmpty {
                Divider()
                    .padding(.top, 16)
                    .padding(.bottom, 12)
                VStack(spacing: 2) {
                    Text("libghostty\(BuildInfo.ghosttyVersion.isEmpty ? "" : " \(BuildInfo.ghosttyVersion)")")
                        .font(.system(size: 12))
                        .foregroundStyle(secondaryFgColor)
                    Text("\(BuildInfo.ghosttySHA)\(BuildInfo.ghosttyDate.isEmpty ? "" : " @ \(BuildInfo.ghosttyDate)")")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(secondaryFgColor.opacity(0.7))
                    Text("© 2024 Mitchell Hashimoto, Ghostty contributors")
                        .font(.system(size: 10))
                        .foregroundStyle(secondaryFgColor.opacity(0.7))
                }
                .textSelection(.enabled)
            }
        }
        .padding(.horizontal, 40)
        .padding(.top, 32)
        .padding(.bottom, 28)
        .frame(width: 320)
        .background(bgColor)
    }
}

#Preview {
    AboutView(bgColor: Color(white: 0.15), fgColor: .white, secondaryFgColor: .white.opacity(0.5), linkColor: Color(.sRGB, red: 0.62, green: 0.81, blue: 0.94))
        .preferredColorScheme(.dark)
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
        window.backgroundColor = .clear
        window.isReleasedWhenClosed = false

        super.init(window: window)

        // Join spatial (leader-key) navigation like a regular window.
        LeaderKeyManager.shared.registerAuxiliaryWindow(window)
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    func show(appearance: NSAppearance, bgColor: Color, fgColor: Color, secondaryFgColor: Color, linkColor: Color) {
        window?.appearance = appearance
        window?.contentView = NSHostingView(rootView: AboutView(bgColor: bgColor, fgColor: fgColor, secondaryFgColor: secondaryFgColor, linkColor: linkColor))
        window?.setContentSize(window!.contentView!.fittingSize)
        window?.center()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // Escape to close
    @objc func cancel(_ sender: Any?) {
        window?.close()
    }
}
