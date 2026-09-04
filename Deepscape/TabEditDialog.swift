import AppKit

/// A sheet for editing a tab. Browser tabs edit both Title and URL; terminal tabs
/// edit Title + Command + an Auto-run toggle; other tabs (split-container) edit the
/// Title only. All modes share one consistent look with OK / Cancel buttons below —
/// unlike the system NSAlert, which renders differently across macOS versions.
class TabEditDialog: NSPanel, NSTextFieldDelegate {
    /// Which set of fields the sheet presents.
    private enum Mode { case browser, titleOnly, terminal }

    private let urlField = NSTextField()
    private let titleField = NSTextField()
    private let commandField = NSTextField()
    private let urlLabel = NSTextField(labelWithString: "URL:")
    private let titleLabel = NSTextField(labelWithString: "Title:")
    private let commandLabel = NSTextField(labelWithString: "Command:")
    private let autorunCheckbox = NSButton(checkboxWithTitle: "Auto-run on open", target: nil, action: nil)
    private let okButton = NSButton()
    private let cancelButton = NSButton()

    /// Called on OK for a browser tab (both URL and title editable).
    var onSubmit: ((URL, String) -> Void)?
    /// Called on OK for a title-only tab.
    var onSubmitTitle: ((String) -> Void)?
    /// Called on OK for a terminal tab: title, command (nil when blank), and autorun.
    var onSubmitTerminal: ((_ title: String, _ command: String?, _ autorun: Bool) -> Void)?

    private var mode: Mode = .browser
    private var modeConstraints: [NSLayoutConstraint] = []

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 0),
            styleMask: [.titled, .utilityWindow],
            backing: .buffered,
            defer: true
        )
        title = ""
        isReleasedWhenClosed = false
        setupUI()
    }

    private func setupUI() {
        setPlaceholder("https://example.com", on: urlField)
        urlField.delegate = self
        urlField.usesSingleLineMode = true
        urlField.cell?.wraps = false
        urlField.cell?.isScrollable = true
        setPlaceholder("", on: titleField)
        titleField.delegate = self
        titleField.usesSingleLineMode = true
        titleField.cell?.wraps = false
        titleField.cell?.isScrollable = true

        setPlaceholder("interactive shell", on: commandField)
        commandField.delegate = self
        commandField.usesSingleLineMode = true
        commandField.cell?.wraps = false
        commandField.cell?.isScrollable = true

        okButton.title = "OK"
        okButton.bezelStyle = .rounded
        okButton.keyEquivalent = "\r"
        okButton.target = self
        okButton.action = #selector(okClicked)

        cancelButton.title = "Cancel"
        cancelButton.bezelStyle = .rounded
        cancelButton.keyEquivalent = "\u{1b}"
        cancelButton.target = self
        cancelButton.action = #selector(cancelClicked)

        let container = NSView()
        contentView = container

        for view in [urlLabel, titleLabel, commandLabel, urlField, titleField,
                     commandField, autorunCheckbox, okButton, cancelButton] {
            view.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(view)
        }
    }

    /// Rebuilds the field layout for the current mode (Title always first; URL, or
    /// Command + Auto-run, below depending on mode). The button row is pinned to the
    /// bottom in every mode.
    private func applyLayout() {
        NSLayoutConstraint.deactivate(modeConstraints)
        urlLabel.isHidden = mode != .browser
        urlField.isHidden = mode != .browser
        commandLabel.isHidden = mode != .terminal
        commandField.isHidden = mode != .terminal
        autorunCheckbox.isHidden = mode != .terminal

        let container = contentView!
        let p: CGFloat = 24
        var c: [NSLayoutConstraint] = [
            titleLabel.topAnchor.constraint(equalTo: container.topAnchor, constant: p),
            titleLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: p),

            titleField.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 4),
            titleField.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: p),
            titleField.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -p),

            // Button row, bottom-right.
            cancelButton.trailingAnchor.constraint(equalTo: okButton.leadingAnchor, constant: -12),
            cancelButton.centerYAnchor.constraint(equalTo: okButton.centerYAnchor),
            okButton.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -p),
            okButton.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -p),
        ]

        switch mode {
        case .browser:
            c += [
                urlLabel.topAnchor.constraint(equalTo: titleField.bottomAnchor, constant: 16),
                urlLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: p),

                urlField.topAnchor.constraint(equalTo: urlLabel.bottomAnchor, constant: 4),
                urlField.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: p),
                urlField.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -p),
                okButton.topAnchor.constraint(equalTo: urlField.bottomAnchor, constant: 20),
            ]
        case .terminal:
            c += [
                commandLabel.topAnchor.constraint(equalTo: titleField.bottomAnchor, constant: 16),
                commandLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: p),

                commandField.topAnchor.constraint(equalTo: commandLabel.bottomAnchor, constant: 4),
                commandField.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: p),
                commandField.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -p),

                autorunCheckbox.topAnchor.constraint(equalTo: commandField.bottomAnchor, constant: 12),
                autorunCheckbox.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: p),
                okButton.topAnchor.constraint(equalTo: autorunCheckbox.bottomAnchor, constant: 20),
            ]
        case .titleOnly:
            c += [
                okButton.topAnchor.constraint(equalTo: titleField.bottomAnchor, constant: 20),
            ]
        }

        modeConstraints = c
        NSLayoutConstraint.activate(c)
    }

    private func setPlaceholder(_ string: String, on field: NSTextField) {
        field.placeholderAttributedString = NSAttributedString(
            string: string,
            attributes: [.foregroundColor: NSColor.white.withAlphaComponent(0.3)]
        )
    }

    private func resolveInput(_ input: String) -> (url: URL, defaultTitle: String)? {
        guard let resolution = InputResolver.resolve(input) else { return nil }
        return (resolution.url, resolution.defaultTitle)
    }

    private func updateTitlePlaceholder() {
        let title = resolveInput(urlField.stringValue)?.defaultTitle ?? ""
        setPlaceholder(title, on: titleField)
    }

    /// Present the browser-tab editor (Title + URL).
    func present(relativeTo parentWindow: NSWindow, url: String = "", title: String = "") {
        mode = .browser
        applyLayout()
        urlField.stringValue = url
        titleField.stringValue = title
        updateTitlePlaceholder()
        parentWindow.beginSheet(self)
        makeFirstResponder(titleField)
    }

    /// Present the title-only editor (no URL field).
    func presentTitleOnly(relativeTo parentWindow: NSWindow, title: String = "") {
        mode = .titleOnly
        applyLayout()
        titleField.stringValue = title
        parentWindow.beginSheet(self)
        makeFirstResponder(titleField)
    }

    /// Present the terminal editor (Title + Command + Auto-run).
    func presentTerminal(relativeTo parentWindow: NSWindow, title: String = "",
                         command: String = "", autorun: Bool = false) {
        mode = .terminal
        applyLayout()
        titleField.stringValue = title
        commandField.stringValue = command
        autorunCheckbox.state = autorun ? .on : .off
        parentWindow.beginSheet(self)
        makeFirstResponder(titleField)
    }

    private func dismiss() {
        sheetParent?.endSheet(self)
    }

    private func submit() {
        switch mode {
        case .browser:
            let input = urlField.stringValue.trimmingCharacters(in: .whitespaces)
            guard !input.isEmpty, let resolved = resolveInput(input) else { return }
            let title = titleField.stringValue.isEmpty
                ? resolved.defaultTitle
                : titleField.stringValue
            onSubmit?(resolved.url, title)
            dismiss()
        case .terminal:
            let title = titleField.stringValue.trimmingCharacters(in: .whitespaces)
            guard !title.isEmpty else { return }
            let trimmedCommand = commandField.stringValue.trimmingCharacters(in: .whitespaces)
            let command = trimmedCommand.isEmpty ? nil : trimmedCommand
            onSubmitTerminal?(title, command, autorunCheckbox.state == .on)
            dismiss()
        case .titleOnly:
            let title = titleField.stringValue.trimmingCharacters(in: .whitespaces)
            guard !title.isEmpty else { return }
            onSubmitTitle?(title)
            dismiss()
        }
    }

    @objc private func okClicked() { submit() }
    @objc private func cancelClicked() { dismiss() }

    // MARK: - NSTextFieldDelegate

    func control(_ control: NSControl, textView: NSTextView,
                 doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            submit()
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            dismiss()
            return true
        }
        return false
    }

    func controlTextDidChange(_ obj: Notification) {
        guard let field = obj.object as? NSTextField, field === urlField else { return }
        updateTitlePlaceholder()
    }
}
