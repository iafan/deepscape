import SwiftUI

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
        window?.contentView = NSHostingView(rootView: AboutView(
            bgColor: bgColor, fgColor: fgColor, secondaryFgColor: secondaryFgColor, linkColor: linkColor,
            feedbackEmail: Self.feedbackEmail,
            onVisitWebsite: Self.openWebsite,
            onEmailFeedback: Self.emailFeedback,
            onCopyFeedbackEmail: Self.copyFeedbackEmail
        ))
        window?.setContentSize(window!.contentView!.fittingSize)
        window?.center()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// In this instance, like every web link activated inside Deepscape (see `LinkRouter.openWeb`).
    private static func openWebsite() {
        LinkRouter.openWeb(URL(string: "https://deepscape.org/")!)
    }

    private static let feedbackEmail = "feedback@deepscape.org"

    private static func emailFeedback() {
        NSWorkspace.shared.open(URL(string: "mailto:\(feedbackEmail)")!)
    }

    private static func copyFeedbackEmail() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(feedbackEmail, forType: .string)
    }

    // Escape to close
    @objc func cancel(_ sender: Any?) {
        window?.close()
    }
}
