//
//  TabEditSheet.swift
//  Deepscape
//
//  A sheet for editing a tab, mirroring the modes of the old AppKit TabEditDialog. Browser
//  tabs edit Title + Initial URL + Auto-open; terminal tabs edit Title + Initial working
//  directory + Command + Auto-run; other tabs (split/group) edit the Title only. Pure
//  SwiftUI so it can be exercised in the DeepscapePreview target without the app; the host
//  injects the URL resolver and the per-mode submit callbacks and wires `dismiss`.
//

import SwiftUI

struct TabEditSheet: View {
    enum Mode: Equatable {
        case browser(initialURL: String, currentURL: String, autoOpen: Bool)
        case terminal(initialDirectory: String, defaultDirectory: String,
                      currentDirectory: String, command: String, autorun: Bool)
        case titleOnly
    }

    private let mode: Mode
    /// The title the sheet opened with, and its auto-managed flag, so submit can tell an
    /// unchanged title (keep the flag) from an edit (make it sticky) or a clear (auto).
    private let originalTitle: String
    private let originalAutoTitle: Bool
    /// The tab's current automatic title: shown as the title field's placeholder and offered
    /// via a "Use current title" link. Empty when there is none.
    private let currentTitle: String
    /// The title a cleared field reverts to (terminal / titleOnly). Browser derives it from
    /// the resolved URL instead.
    private let fallbackTitle: String
    /// Resolves a browser URL string to a URL + default title; nil when the input is invalid
    /// (submit is then blocked and the sheet stays open). Injected so this view needn't
    /// depend on InputResolver, keeping it buildable in the preview target.
    private let resolveURL: (String) -> (url: URL, defaultTitle: String)?

    private let onBrowserSubmit: (_ url: URL?, _ title: String, _ autoTitle: Bool, _ autoOpen: Bool) -> Void
    private let onTerminalSubmit: (_ title: String, _ initialDirectory: String?,
                                   _ command: String?, _ autorun: Bool, _ autoTitle: Bool) -> Void
    private let onTitleSubmit: (_ title: String, _ autoTitle: Bool) -> Void
    private let dismiss: () -> Void

    @State private var titleText: String
    @State private var urlText: String
    @State private var dirText: String
    @State private var commandText: String
    @State private var autoOpen: Bool
    @State private var autorun: Bool
    @FocusState private var titleFocused: Bool

    init(mode: Mode, title: String, autoTitle: Bool, currentTitle: String = "",
         fallbackTitle: String = "",
         resolveURL: @escaping (String) -> (url: URL, defaultTitle: String)? = { _ in nil },
         onBrowserSubmit: @escaping (URL?, String, Bool, Bool) -> Void = { _, _, _, _ in },
         onTerminalSubmit: @escaping (String, String?, String?, Bool, Bool) -> Void = { _, _, _, _, _ in },
         onTitleSubmit: @escaping (String, Bool) -> Void = { _, _ in },
         dismiss: @escaping () -> Void = {}) {
        self.mode = mode
        self.originalTitle = title
        self.originalAutoTitle = autoTitle
        self.currentTitle = currentTitle
        self.fallbackTitle = fallbackTitle
        self.resolveURL = resolveURL
        self.onBrowserSubmit = onBrowserSubmit
        self.onTerminalSubmit = onTerminalSubmit
        self.onTitleSubmit = onTitleSubmit
        self.dismiss = dismiss

        // An auto-titled tab leaves the field blank so the auto title shows as the
        // placeholder; a sticky (user-chosen) title is shown as the editable value.
        _titleText = State(initialValue: autoTitle ? "" : title)
        switch mode {
        case let .browser(initialURL, _, autoOpen):
            _urlText = State(initialValue: initialURL)
            _autoOpen = State(initialValue: autoOpen)
            _dirText = State(initialValue: "")
            _commandText = State(initialValue: "")
            _autorun = State(initialValue: false)
        case let .terminal(initialDirectory, _, _, command, autorun):
            _dirText = State(initialValue: initialDirectory)
            _commandText = State(initialValue: command)
            _autorun = State(initialValue: autorun)
            _urlText = State(initialValue: "")
            _autoOpen = State(initialValue: false)
        case .titleOnly:
            _urlText = State(initialValue: "")
            _dirText = State(initialValue: "")
            _commandText = State(initialValue: "")
            _autoOpen = State(initialValue: false)
            _autorun = State(initialValue: false)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            fieldRow(label: "Title:",
                     link: titleLinkVisible ? ("Use current title", { titleText = currentTitle }) : nil) {
                TextField(currentTitle, text: $titleText)
                    .focused($titleFocused)
            }

            switch mode {
            case let .browser(_, currentURL, _):
                fieldRow(label: "Initial URL:",
                         link: currentURL.isEmpty ? nil : ("Use current URL", { urlText = currentURL })) {
                    TextField(currentURL.isEmpty ? "https://example.com" : currentURL, text: $urlText)
                }
                Toggle("Auto-open", isOn: $autoOpen)

            case let .terminal(_, defaultDirectory, currentDirectory, _, _):
                fieldRow(label: "Initial working directory:",
                         link: currentDirectory.isEmpty ? nil : ("Use current directory", { dirText = currentDirectory })) {
                    TextField(currentDirectory.isEmpty ? defaultDirectory : currentDirectory, text: $dirText)
                }
                fieldRow(label: "Command:", link: nil) {
                    TextField("", text: $commandText)
                }
                Toggle("Auto-run on open", isOn: $autorun)

            case .titleOnly:
                EmptyView()
            }

            HStack {
                Spacer()
                Button("Cancel", action: dismiss)
                    .keyboardShortcut(.cancelAction)
                Button("OK", action: submit)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
            .buttonBorderShape(.capsule)
            .controlSize(.large)
        }
        .textFieldStyle(.roundedBorder)
        .onSubmit(submit)
        .padding(24)
        .frame(width: 480)
        .onAppear { titleFocused = true }
    }

    /// A labeled field row: the label with an optional trailing link, then the field below.
    @ViewBuilder
    private func fieldRow<Field: View>(label: String, link: (title: String, action: () -> Void)?,
                                       @ViewBuilder field: () -> Field) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label).foregroundStyle(.secondary)
                Spacer()
                if let link {
                    Button(link.title, action: link.action)
                        .buttonStyle(.link)
                        .font(.callout)
                }
            }
            field()
        }
    }

    private var titleLinkVisible: Bool {
        !currentTitle.isEmpty && currentTitle != titleText
    }

    /// Resolve the title field into a final title and its auto-managed flag:
    /// - cleared   → `defaultWhenEmpty`, auto-managed (the tab reverts to auto-labeling)
    /// - edited    → the typed title, sticky (user-chosen)
    /// - unchanged → the original title, keeping whatever flag it had
    private func resolveTitle(defaultWhenEmpty: String) -> (title: String, autoTitle: Bool) {
        let typed = titleText.trimmingCharacters(in: .whitespaces)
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
            let input = urlText.trimmingCharacters(in: .whitespaces)
            // A blank field means "no explicit initial URL" (nil); a non-empty field must
            // resolve to a valid URL, otherwise keep the sheet open.
            let resolved = input.isEmpty ? nil : resolveURL(input)
            if !input.isEmpty, resolved == nil { return }
            let (title, autoTitle) = resolveTitle(defaultWhenEmpty: resolved?.defaultTitle ?? "")
            onBrowserSubmit(resolved?.url, title, autoTitle, autoOpen)
            dismiss()

        case .terminal:
            let (title, autoTitle) = resolveTitle(defaultWhenEmpty: fallbackTitle)
            let trimmedDir = dirText.trimmingCharacters(in: .whitespaces)
            // Store an absolute path so it round-trips regardless of the app's cwd; expand a
            // leading ~ the way the shell would.
            let initialDirectory = trimmedDir.isEmpty ? nil : (trimmedDir as NSString).expandingTildeInPath
            let trimmedCommand = commandText.trimmingCharacters(in: .whitespaces)
            onTerminalSubmit(title, initialDirectory, trimmedCommand.isEmpty ? nil : trimmedCommand,
                             autorun, autoTitle)
            dismiss()

        case .titleOnly:
            let (title, autoTitle) = resolveTitle(defaultWhenEmpty: fallbackTitle)
            onTitleSubmit(title, autoTitle)
            dismiss()
        }
    }
}

#Preview("Browser") {
    TabEditSheet(
        mode: .browser(initialURL: "https://example.com", currentURL: "https://example.com/deep/page", autoOpen: true),
        title: "My tab", autoTitle: false, currentTitle: "Example Domain",
        resolveURL: { input in URL(string: input).map { ($0, "Example") } }
    )
}

#Preview("Terminal") {
    TabEditSheet(
        mode: .terminal(initialDirectory: "", defaultDirectory: "~/Projects/Deepscape",
                        currentDirectory: "~/Projects/Deepscape/app", command: "npm run dev", autorun: true),
        title: "", autoTitle: true, currentTitle: "Terminal", fallbackTitle: "Terminal"
    )
}

#Preview("Title only") {
    TabEditSheet(mode: .titleOnly, title: "Group", autoTitle: false,
                 currentTitle: "Group", fallbackTitle: "Group")
}
