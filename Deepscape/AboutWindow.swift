import SwiftUI

struct AboutView: View {
    let bgColor: Color
    let fgColor: Color
    let secondaryFgColor: Color
    let linkColor: Color
    let feedbackEmail: String
    let onVisitWebsite: () -> Void
    let onEmailFeedback: () -> Void
    let onCopyFeedbackEmail: () -> Void

    private var descriptor: BuildDescriptor { .current }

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
                Text(descriptor.versionLine)
                    .font(.system(size: 12))
                    .foregroundStyle(secondaryFgColor)
                if !descriptor.detailLine.isEmpty {
                    Text(descriptor.detailLine)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(secondaryFgColor.opacity(0.7))
                    if descriptor.showsUncommitted {
                        Text(descriptor.uncommittedLine)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(secondaryFgColor.opacity(0.7))
                    }
                }
            }
            .textSelection(.enabled)
            .padding(.bottom, 20)

            // Description
            Text("Layout manager + browser + terminal emulator that helps you organize any kind of work.")
                .font(.system(size: 12))
                .foregroundStyle(fgColor.opacity(0.7))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .lineSpacing(2)
                .padding(.bottom, 20)

            // Website and feedback links
            VStack(spacing: 6) {
                Button(action: onVisitWebsite) {
                    linkLabel("Visit Website")
                }
                .buttonStyle(.plain)
                .pointingHandOnHover()

                Menu {
                    Button("Open in Mail App", action: onEmailFeedback)
                    Button("Copy Email Address", action: onCopyFeedbackEmail)
                } label: {
                    linkLabel(feedbackEmail)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .pointingHandOnHover()
            }
            .padding(.bottom, 20)

            // Copyright
            Text("© 2026 Igor Afanasyev\nReleased under the MIT License")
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

    private func linkLabel(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 12))
            .foregroundStyle(linkColor)
    }
}

#Preview {
    AboutView(
        bgColor: Color(white: 0.15), fgColor: .white, secondaryFgColor: .white.opacity(0.5),
        linkColor: Color(.sRGB, red: 0.62, green: 0.81, blue: 0.94),
        feedbackEmail: "feedback@deepscape.org",
        onVisitWebsite: {}, onEmailFeedback: {}, onCopyFeedbackEmail: {}
    )
    .preferredColorScheme(.dark)
}
