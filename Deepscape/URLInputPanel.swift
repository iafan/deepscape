import AppKit

class URLInputPanel: NSPanel, NSTextFieldDelegate {
    private let urlField = NSTextField()
    private let titleField = NSTextField()
    var onSubmit: ((URL, String) -> Void)?

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 0),
            styleMask: [.titled],
            backing: .buffered,
            defer: true
        )
        title = ""
        isReleasedWhenClosed = false
        setupUI()
    }

    private func setupUI() {
        let urlLabel = NSTextField(labelWithString: "URL:")
        let titleLabel = NSTextField(labelWithString: "Title:")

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

        let container = NSView()
        contentView = container

        for view in [urlLabel, titleLabel, urlField, titleField] {
            view.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(view)
        }

        let p: CGFloat = 24
        NSLayoutConstraint.activate([
            urlLabel.topAnchor.constraint(equalTo: container.topAnchor, constant: p),
            urlLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: p),

            titleLabel.topAnchor.constraint(equalTo: urlLabel.topAnchor),
            titleLabel.leadingAnchor.constraint(equalTo: titleField.leadingAnchor),

            urlField.topAnchor.constraint(equalTo: urlLabel.bottomAnchor, constant: 4),
            urlField.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: p),
            urlField.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -p),

            titleField.topAnchor.constraint(equalTo: urlField.topAnchor),
            titleField.leadingAnchor.constraint(equalTo: urlField.trailingAnchor, constant: 8),
            titleField.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -p),
            titleField.bottomAnchor.constraint(equalTo: urlField.bottomAnchor),

            urlField.widthAnchor.constraint(equalTo: titleField.widthAnchor, multiplier: 2.5),
        ])
    }

    private func setPlaceholder(_ string: String, on field: NSTextField) {
        field.placeholderAttributedString = NSAttributedString(
            string: string,
            attributes: [.foregroundColor: NSColor.white.withAlphaComponent(0.3)]
        )
    }

    private func resolveInput(_ input: String) -> (url: URL, defaultTitle: String)? {
        var s = input
        if s.hasPrefix("/") { s = "file://" + s }
        if s.hasPrefix("file://") {
            let path = String(s.dropFirst(7))
            let filename = URL(fileURLWithPath: path).lastPathComponent
            guard let url = URL(string: s) else { return nil }
            return (url, filename.isEmpty ? "" : filename)
        }
        if !s.contains("://") { s = "https://" + s }
        guard let url = URL(string: s), let host = url.host else { return nil }
        let title = url.port != nil ? "\(host):\(url.port!)" : host
        return (url, title)
    }

    private func updateTitlePlaceholder() {
        let title = resolveInput(urlField.stringValue)?.defaultTitle ?? ""
        setPlaceholder(title, on: titleField)
    }

    func present(relativeTo parentWindow: NSWindow, url: String = "", title: String = "") {
        urlField.stringValue = url
        titleField.stringValue = title
        updateTitlePlaceholder()
        parentWindow.beginSheet(self)
        makeFirstResponder(urlField)
    }

    private func dismiss() {
        sheetParent?.endSheet(self)
    }

    private func submit() {
        let input = urlField.stringValue.trimmingCharacters(in: .whitespaces)
        guard !input.isEmpty, let resolved = resolveInput(input) else { return }
        let title = titleField.stringValue.isEmpty
            ? resolved.defaultTitle
            : titleField.stringValue
        onSubmit?(resolved.url, title)
        dismiss()
    }

    // MARK: - NSTextFieldDelegate

    func control(_ control: NSControl, textView: NSTextView,
                 doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            submit()
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            let field = control as! NSTextField
            if field.stringValue.isEmpty {
                dismiss()
            } else {
                field.stringValue = ""
            }
            return true
        }
        return false
    }

    func controlTextDidChange(_ obj: Notification) {
        guard let field = obj.object as? NSTextField, field === urlField else { return }
        updateTitlePlaceholder()
    }
}
