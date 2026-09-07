import AppKit

/// A sheet for editing a tab. Browser tabs edit both Title and URL; terminal tabs
/// edit Title + Initial directory + Command + an Auto-run toggle; other tabs
/// (split-container) edit the Title only. All modes share one consistent look with
/// OK / Cancel buttons below — unlike the system NSAlert, which renders differently
/// across macOS versions.
class TabEditDialog: NSPanel, NSTextFieldDelegate {
    /// Which set of fields the sheet presents.
    private enum Mode { case browser, titleOnly, terminal }

    private let urlField = NSTextField()
    private let titleField = NSTextField()
    private let initialDirField = NSTextField()
    private let commandField = NSTextField()
    private let urlLabel = NSTextField(labelWithString: "Initial URL:")
    private let titleLabel = NSTextField(labelWithString: "Title:")
    private let initialDirLabel = NSTextField(labelWithString: "Initial working directory:")
    /// A link on the initial-directory / URL row that fills the field with the surface's live
    /// current directory / URL. Hidden when there is no known current value.
    private let useCurrentButton = LinkButton()
    /// A link on the title row that fills the field with the tab's current automatic title.
    /// Hidden when there is no known automatic title.
    private let useCurrentTitleButton = LinkButton()
    private let commandLabel = NSTextField(labelWithString: "Command:")
    private let autorunCheckbox = NSButton(checkboxWithTitle: "Auto-run on open", target: nil, action: nil)
    /// Browser analogue of the terminal's auto-run: when off, an Initial URL tab shows a
    /// "click to open" card instead of loading the page immediately.
    private let autoOpenCheckbox = NSButton(checkboxWithTitle: "Auto-open", target: nil, action: nil)
    private let okButton = NSButton()
    private let cancelButton = NSButton()

    /// Called on OK for a browser tab (both initial URL and title editable). The URL is nil
    /// when the field is left blank (no explicit seed). `autoTitle` reports whether the
    /// resulting title is auto-managed (see `resolveTitle`); `autoOpen` whether the tab
    /// loads its URL immediately (vs. showing a "click to open" card).
    var onSubmit: ((_ url: URL?, _ title: String, _ autoTitle: Bool, _ autoOpen: Bool) -> Void)?
    /// Called on OK for a title-only tab.
    var onSubmitTitle: ((_ title: String, _ autoTitle: Bool) -> Void)?
    /// Called on OK for a terminal tab: title, initial working directory (nil when blank),
    /// command (nil when blank), autorun, and whether the title is auto-managed.
    var onSubmitTerminal: ((_ title: String, _ initialDirectory: String?,
                            _ command: String?, _ autorun: Bool, _ autoTitle: Bool) -> Void)?

    private var mode: Mode = .browser
    private var modeConstraints: [NSLayoutConstraint] = []
    /// The terminal's live current directory, inserted by the "Use current" link.
    private var currentDirectory: String = ""
    /// The browser's live current URL, inserted by the browser "Use current" link.
    private var currentURLString: String = ""
    /// The tab's current automatic title, inserted by the "Use current title" link.
    private var currentTitleString: String = ""
    /// The title the sheet opened with, and its auto-managed flag, so submit can tell an
    /// unchanged title (keep the flag) from an edit (make it sticky) or a clear (auto).
    private var originalTitle: String = ""
    private var originalAutoTitle: Bool = false
    /// The title to fall back to when the field is cleared (non-browser modes); browser
    /// mode derives it from the URL instead.
    private var fallbackTitle: String = ""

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

        initialDirField.delegate = self
        initialDirField.usesSingleLineMode = true
        initialDirField.cell?.wraps = false
        initialDirField.cell?.isScrollable = true

        useCurrentButton.isBordered = false
        useCurrentButton.bezelStyle = .inline
        useCurrentButton.setButtonType(.momentaryChange)
        useCurrentButton.target = self
        useCurrentButton.action = #selector(useCurrentClicked)

        useCurrentTitleButton.isBordered = false
        useCurrentTitleButton.bezelStyle = .inline
        useCurrentTitleButton.setButtonType(.momentaryChange)
        useCurrentTitleButton.target = self
        useCurrentTitleButton.action = #selector(useCurrentTitleClicked)
        setLinkTitle("Use current title", on: useCurrentTitleButton)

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

        for view in [urlLabel, titleLabel, initialDirLabel, commandLabel, urlField, titleField,
                     initialDirField, commandField, useCurrentButton, useCurrentTitleButton,
                     autorunCheckbox, autoOpenCheckbox, okButton, cancelButton] {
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
        initialDirLabel.isHidden = mode != .terminal
        initialDirField.isHidden = mode != .terminal
        // Actual visibility depends on whether a live value exists; the presenters refine
        // this. Hidden by default; each presenter re-shows the links it has values for.
        useCurrentButton.isHidden = true
        useCurrentTitleButton.isHidden = true
        commandLabel.isHidden = mode != .terminal
        commandField.isHidden = mode != .terminal
        autorunCheckbox.isHidden = mode != .terminal
        autoOpenCheckbox.isHidden = mode != .browser

        let container = contentView!
        let p: CGFloat = 24
        var c: [NSLayoutConstraint] = [
            titleLabel.topAnchor.constraint(equalTo: container.topAnchor, constant: p),
            titleLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: p),

            useCurrentTitleButton.leadingAnchor.constraint(greaterThanOrEqualTo: titleLabel.trailingAnchor, constant: 8),
            useCurrentTitleButton.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -p),
            useCurrentTitleButton.firstBaselineAnchor.constraint(equalTo: titleLabel.firstBaselineAnchor),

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

                useCurrentButton.leadingAnchor.constraint(greaterThanOrEqualTo: urlLabel.trailingAnchor, constant: 8),
                useCurrentButton.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -p),
                useCurrentButton.firstBaselineAnchor.constraint(equalTo: urlLabel.firstBaselineAnchor),

                urlField.topAnchor.constraint(equalTo: urlLabel.bottomAnchor, constant: 4),
                urlField.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: p),
                urlField.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -p),

                autoOpenCheckbox.topAnchor.constraint(equalTo: urlField.bottomAnchor, constant: 12),
                autoOpenCheckbox.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: p),
                okButton.topAnchor.constraint(equalTo: autoOpenCheckbox.bottomAnchor, constant: 20),
            ]
        case .terminal:
            c += [
                initialDirLabel.topAnchor.constraint(equalTo: titleField.bottomAnchor, constant: 16),
                initialDirLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: p),

                useCurrentButton.leadingAnchor.constraint(greaterThanOrEqualTo: initialDirLabel.trailingAnchor, constant: 8),
                useCurrentButton.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -p),
                useCurrentButton.firstBaselineAnchor.constraint(equalTo: initialDirLabel.firstBaselineAnchor),

                initialDirField.topAnchor.constraint(equalTo: initialDirLabel.bottomAnchor, constant: 4),
                initialDirField.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: p),
                initialDirField.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -p),

                commandLabel.topAnchor.constraint(equalTo: initialDirField.bottomAnchor, constant: 16),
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

    /// Styles a borderless link-button's title (blue, small system font).
    private func setLinkTitle(_ string: String, on button: NSButton) {
        button.attributedTitle = NSAttributedString(
            string: string,
            attributes: [
                .foregroundColor: NSColor.linkColor,
                .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
            ]
        )
    }

    private func setPlaceholder(_ string: String, on field: NSTextField) {
        // Pin the font to the field's own, otherwise the placeholder is drawn at a smaller
        // default size once the field editor takes over on focus (an AppKit quirk).
        field.placeholderAttributedString = NSAttributedString(
            string: string,
            attributes: [
                .foregroundColor: NSColor.white.withAlphaComponent(0.3),
                .font: field.font ?? NSFont.systemFont(ofSize: NSFont.systemFontSize),
            ]
        )
    }

    private func resolveInput(_ input: String) -> (url: URL, defaultTitle: String)? {
        guard let resolution = InputResolver.resolve(input) else { return nil }
        return (resolution.url, resolution.defaultTitle)
    }

    /// Set up the title row from the tab's current automatic title: shown as the field's
    /// placeholder, and offered via a "Use current title" link (hidden when there is no auto
    /// title or it already matches what's in the field). Call after setting the field's value.
    private func configureTitleRow(currentTitle: String) {
        currentTitleString = currentTitle
        setPlaceholder(currentTitle, on: titleField)
        useCurrentTitleButton.isHidden = currentTitle.isEmpty || currentTitle == titleField.stringValue
    }

    /// Present the browser-tab editor (Title + Initial URL). The field shows the tab's
    /// initial (seed) URL. `currentURL` is the page's live URL; when it's non-empty and
    /// differs from the initial one, a "Use current URL" link appears that fills the field
    /// with it (so the user can adopt where they've navigated as the new initial URL).
    /// `autoTitle` is the tab's current auto-managed flag, echoed back unchanged when the
    /// title isn't edited.
    func present(relativeTo parentWindow: NSWindow, initialURL: String = "", currentURL: String = "",
                 title: String = "", autoTitle: Bool = false, currentTitle: String = "",
                 autoOpen: Bool = false) {
        mode = .browser
        rememberOriginal(title: title, autoTitle: autoTitle)
        applyLayout()
        autoOpenCheckbox.state = autoOpen ? .on : .off
        urlField.stringValue = initialURL
        // Prefer the tab's live URL as the placeholder hint; fall back to a generic example.
        setPlaceholder(currentURL.isEmpty ? "https://example.com" : currentURL, on: urlField)
        currentURLString = currentURL
        setLinkTitle("Use current URL", on: useCurrentButton)
        useCurrentButton.isHidden = currentURL.isEmpty
        // An auto-titled tab leaves the field blank so the auto title shows as the
        // placeholder; a sticky (user-chosen) title is shown as the editable value.
        titleField.stringValue = autoTitle ? "" : title
        configureTitleRow(currentTitle: currentTitle)
        parentWindow.beginSheet(self)
        makeFirstResponder(titleField)
    }

    /// Present the title-only editor (no URL field). `defaultTitle` labels the tab when the
    /// field is cleared (which makes the title auto-managed again).
    func presentTitleOnly(relativeTo parentWindow: NSWindow, title: String = "",
                          autoTitle: Bool = false, defaultTitle: String = "",
                          currentTitle: String = "") {
        mode = .titleOnly
        rememberOriginal(title: title, autoTitle: autoTitle)
        fallbackTitle = defaultTitle
        applyLayout()
        titleField.stringValue = autoTitle ? "" : title
        configureTitleRow(currentTitle: currentTitle)
        parentWindow.beginSheet(self)
        makeFirstResponder(titleField)
    }

    /// Present the terminal editor (Title + Initial working directory + Command + Auto-run).
    /// `defaultDirectory` is the path a blank field falls back to (the project directory);
    /// it's shown grayed as the field's placeholder so the user sees where blank lands.
    /// `currentDirectory` is the terminal's live cwd; when non-empty, a "Use current" link
    /// appears that fills the field with it.
    func presentTerminal(relativeTo parentWindow: NSWindow, title: String = "",
                         autoTitle: Bool = false, defaultTitle: String = "",
                         initialDirectory: String = "", defaultDirectory: String = "",
                         currentDirectory: String = "", command: String = "",
                         autorun: Bool = false, currentTitle: String = "") {
        mode = .terminal
        rememberOriginal(title: title, autoTitle: autoTitle)
        fallbackTitle = defaultTitle
        applyLayout()
        titleField.stringValue = autoTitle ? "" : title
        configureTitleRow(currentTitle: currentTitle)
        // Prefer the terminal's live directory as the placeholder hint; fall back to where a
        // blank field lands (the project directory).
        setPlaceholder(currentDirectory.isEmpty ? defaultDirectory : currentDirectory, on: initialDirField)
        initialDirField.stringValue = initialDirectory
        self.currentDirectory = currentDirectory
        setLinkTitle("Use current directory", on: useCurrentButton)
        useCurrentButton.isHidden = currentDirectory.isEmpty
        commandField.stringValue = command
        autorunCheckbox.state = autorun ? .on : .off
        parentWindow.beginSheet(self)
        makeFirstResponder(titleField)
    }

    private func dismiss() {
        sheetParent?.endSheet(self)
    }

    private func rememberOriginal(title: String, autoTitle: Bool) {
        originalTitle = title
        originalAutoTitle = autoTitle
    }

    /// Resolve the title field into a final title and its auto-managed flag:
    /// - cleared     → `defaultWhenEmpty`, auto-managed (the tab reverts to auto-labeling)
    /// - edited      → the typed title, sticky (user-chosen)
    /// - unchanged   → the original title, keeping whatever flag it had (opening + OK
    ///                 without touching the field must not make an auto title sticky)
    private func resolveTitle(defaultWhenEmpty: String) -> (title: String, autoTitle: Bool) {
        let typed = titleField.stringValue.trimmingCharacters(in: .whitespaces)
        if typed.isEmpty {
            return (defaultWhenEmpty, true)
        } else if typed != originalTitle {
            return (typed, false)
        } else {
            return (typed, originalAutoTitle)
        }
    }

    private func submit() {
        switch mode {
        case .browser:
            let input = urlField.stringValue.trimmingCharacters(in: .whitespaces)
            // A blank field means "no explicit initial URL" (nil); a non-empty field must
            // resolve to a valid URL, otherwise keep the sheet open.
            let resolved = input.isEmpty ? nil : resolveInput(input)
            if !input.isEmpty, resolved == nil { return }
            let (title, autoTitle) = resolveTitle(defaultWhenEmpty: resolved?.defaultTitle ?? "")
            onSubmit?(resolved?.url, title, autoTitle, autoOpenCheckbox.state == .on)
            dismiss()
        case .terminal:
            let (title, autoTitle) = resolveTitle(defaultWhenEmpty: fallbackTitle)
            let trimmedDir = initialDirField.stringValue.trimmingCharacters(in: .whitespaces)
            // Store an absolute path so it round-trips regardless of the app's cwd; expand
            // a leading ~ the way the shell would.
            let initialDirectory = trimmedDir.isEmpty
                ? nil : (trimmedDir as NSString).expandingTildeInPath
            let trimmedCommand = commandField.stringValue.trimmingCharacters(in: .whitespaces)
            let command = trimmedCommand.isEmpty ? nil : trimmedCommand
            onSubmitTerminal?(title, initialDirectory, command, autorunCheckbox.state == .on, autoTitle)
            dismiss()
        case .titleOnly:
            let (title, autoTitle) = resolveTitle(defaultWhenEmpty: fallbackTitle)
            onSubmitTitle?(title, autoTitle)
            dismiss()
        }
    }

    @objc private func okClicked() { submit() }
    @objc private func cancelClicked() { dismiss() }
    @objc private func useCurrentClicked() {
        switch mode {
        case .browser:
            urlField.stringValue = currentURLString
            makeFirstResponder(urlField)
        case .terminal:
            initialDirField.stringValue = currentDirectory
            makeFirstResponder(initialDirField)
        case .titleOnly:
            break
        }
    }

    @objc private func useCurrentTitleClicked() {
        titleField.stringValue = currentTitleString
        makeFirstResponder(titleField)
    }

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

}

/// A borderless text button that shows the pointing-hand cursor on hover, like a hyperlink.
private final class LinkButton: NSButton {
    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }
}
