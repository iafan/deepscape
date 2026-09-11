import AppKit

/// A sheet that asks whether to hand an external-scheme link (zoommtg://, slack://,
/// mailto:, msteams://, …) off to another application. Presented when a page tries to
/// navigate to a scheme WebKit can't load itself, so the link isn't silently swallowed.
/// Shares the OK/Cancel-below look of `TabEditDialog` rather than a system NSAlert, so it
/// renders consistently across macOS versions.
class ExternalLinkDialog: NSPanel {
    private let headingLabel = NSTextField(labelWithString: "")
    private let messageLabel = NSTextField(labelWithString: "")
    private let urlLabel = NSTextField(labelWithString: "")
    private let openButton = NSButton()
    private let cancelButton = NSButton()

    /// Called when the user chooses Open; the sheet is dismissed either way.
    private var onOpen: (() -> Void)?

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 0),
            styleMask: [.titled, .utilityWindow],
            backing: .buffered,
            defer: true
        )
        title = ""
        isReleasedWhenClosed = false
        setupUI()
    }

    private func setupUI() {
        headingLabel.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        headingLabel.stringValue = "Open link in another app?"

        messageLabel.font = .systemFont(ofSize: NSFont.systemFontSize)
        messageLabel.textColor = .secondaryLabelColor
        messageLabel.stringValue = "This link will open outside Deepscape, in another application:"
        messageLabel.lineBreakMode = .byWordWrapping
        messageLabel.maximumNumberOfLines = 0

        urlLabel.font = .systemFont(ofSize: NSFont.systemFontSize)
        urlLabel.lineBreakMode = .byTruncatingTail
        urlLabel.maximumNumberOfLines = 2
        urlLabel.cell?.truncatesLastVisibleLine = true

        openButton.title = "Open"
        openButton.bezelStyle = .rounded
        openButton.keyEquivalent = "\r"
        openButton.target = self
        openButton.action = #selector(openClicked)

        cancelButton.title = "Cancel"
        cancelButton.bezelStyle = .rounded
        cancelButton.keyEquivalent = "\u{1b}"
        cancelButton.target = self
        cancelButton.action = #selector(cancelClicked)

        let container = NSView()
        contentView = container

        for view in [headingLabel, messageLabel, urlLabel, openButton, cancelButton] {
            view.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(view)
        }

        let p: CGFloat = 24
        // Pin the panel to a fixed width so a long URL (which has no spaces to wrap on)
        // truncates inside the dialog rather than stretching it horizontally.
        container.widthAnchor.constraint(equalToConstant: 480).isActive = true
        NSLayoutConstraint.activate([
            headingLabel.topAnchor.constraint(equalTo: container.topAnchor, constant: p),
            headingLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: p),
            headingLabel.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -p),

            messageLabel.topAnchor.constraint(equalTo: headingLabel.bottomAnchor, constant: 10),
            messageLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: p),
            messageLabel.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -p),

            urlLabel.topAnchor.constraint(equalTo: messageLabel.bottomAnchor, constant: 12),
            urlLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: p),
            urlLabel.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -p),

            cancelButton.trailingAnchor.constraint(equalTo: openButton.leadingAnchor, constant: -12),
            cancelButton.centerYAnchor.constraint(equalTo: openButton.centerYAnchor),
            openButton.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -p),
            openButton.topAnchor.constraint(equalTo: urlLabel.bottomAnchor, constant: 24),
            openButton.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -p),
        ])
    }

    /// Present the sheet for `url` on `parentWindow`. `onOpen` runs only if the user
    /// chooses Open.
    func present(relativeTo parentWindow: NSWindow, url: URL, onOpen: @escaping () -> Void) {
        self.onOpen = onOpen
        urlLabel.stringValue = url.absoluteString
        parentWindow.beginSheet(self)
        makeFirstResponder(openButton)
    }

    private func dismiss() {
        sheetParent?.endSheet(self)
        onOpen = nil
    }

    @objc private func openClicked() {
        let action = onOpen
        dismiss()
        action?()
    }

    @objc private func cancelClicked() { dismiss() }

    override func cancelOperation(_ sender: Any?) { dismiss() }
}
