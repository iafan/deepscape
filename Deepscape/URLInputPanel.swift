import AppKit

class URLInputPanel: NSPanel, NSTextFieldDelegate {
    private let urlField = NSTextField()
    private let titleField = NSTextField()
    private var titleManuallyEdited = false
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

        urlField.placeholderString = "https://example.com"
        urlField.delegate = self
        titleField.placeholderString = "example.com"
        titleField.delegate = self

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

    func present(relativeTo parentWindow: NSWindow, url: String = "", title: String = "") {
        urlField.stringValue = url
        titleField.stringValue = title
        titleManuallyEdited = !title.isEmpty
        parentWindow.beginSheet(self)
        makeFirstResponder(urlField)
    }

    private func dismiss() {
        sheetParent?.endSheet(self)
    }

    private func submit() {
        var urlString = urlField.stringValue.trimmingCharacters(in: .whitespaces)
        guard !urlString.isEmpty else { return }
        if !urlString.contains("://") {
            urlString = "https://" + urlString
        }
        guard let url = URL(string: urlString) else { return }
        let title = titleField.stringValue.isEmpty
            ? (url.host ?? urlString)
            : titleField.stringValue
        onSubmit?(url, title)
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
                if field === titleField {
                    titleManuallyEdited = false
                }
            }
            return true
        }
        return false
    }

    func controlTextDidChange(_ obj: Notification) {
        guard let field = obj.object as? NSTextField else { return }
        if field === titleField {
            titleManuallyEdited = true
            return
        }
        guard field === urlField, !titleManuallyEdited else { return }
        var s = field.stringValue
        if !s.contains("://") { s = "https://" + s }
        if let url = URL(string: s), let host = url.host {
            titleField.stringValue = url.port != nil ? "\(host):\(url.port!)" : host
        } else {
            titleField.stringValue = ""
        }
    }
}
