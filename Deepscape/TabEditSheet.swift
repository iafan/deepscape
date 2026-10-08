//
//  TabEditSheet.swift
//  Deepscape
//
//  A sheet for editing a tab, mirroring the modes of the old AppKit TabEditDialog. Browser
//  tabs edit Title + Initial URL + Auto-open; terminal tabs edit Title + Initial working
//  directory + Command + Auto-run; other tabs (split/group) edit the Title only. Pure
//  SwiftUI so it can be exercised in the DeepscapePreview target without the app; the
//  host injects the URL resolver, the app options loader and the per-mode submit callbacks,
//  and wires `dismiss`.
//

import SwiftUI

struct TabEditSheet: View {
    enum Mode: Equatable {
        case browser(initialURL: String, currentURL: String, autoOpen: Bool)
        case terminal(initialDirectory: String, defaultDirectory: String,
                      currentDirectory: String, command: String, autorun: Bool)
        /// A plugin (app) tab: Title plus a field per declared property, seeded from the
        /// surface's current `args`.
        case plugin(app: String, properties: [AppProperty], values: [String: String])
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
    /// Resolves a browser URL string to a URL + default title; nil when the input is invalid
    /// (submit is then blocked and the sheet stays open). Injected so this view needn't
    /// depend on InputResolver, keeping it buildable in the preview target.
    private let resolveURL: (String) -> (url: URL, defaultTitle: String)?
    /// Asks an app for its runtime properties (see `AppPropertyFields`).
    private let loadProperties: (_ app: String, _ values: [String: String]) async -> [AppProperty.Patch]?

    private let onBrowserSubmit: (_ url: URL?, _ title: String, _ autoTitle: Bool, _ autoOpen: Bool) -> Void
    private let onTerminalSubmit: (_ title: String, _ initialDirectory: String?,
                                   _ command: String?, _ autorun: Bool, _ autoTitle: Bool) -> Void
    private let onPluginSubmit: (_ title: String, _ autoTitle: Bool, _ args: [String: String]) -> Void
    private let onTitleSubmit: (_ title: String, _ autoTitle: Bool) -> Void
    private let dismiss: () -> Void

    @State private var titleText: String
    @State private var urlText: String
    @State private var dirText: String
    @State private var commandText: String
    @State private var autoOpen: Bool
    @State private var autorun: Bool
    /// Live values for the plugin mode's declared properties, keyed by property key. Seeded
    /// from the surface's current args (falling back to each property's `default`).
    @State private var propertyValues: [String: String]
    @FocusState private var titleFocused: Bool

    init(mode: Mode, title: String, autoTitle: Bool, currentTitle: String = "",
         resolveURL: @escaping (String) -> (url: URL, defaultTitle: String)? = { _ in nil },
         loadProperties: @escaping (String, [String: String]) async -> [AppProperty.Patch]? = { _, _ in nil },
         onBrowserSubmit: @escaping (URL?, String, Bool, Bool) -> Void = { _, _, _, _ in },
         onTerminalSubmit: @escaping (String, String?, String?, Bool, Bool) -> Void = { _, _, _, _, _ in },
         onPluginSubmit: @escaping (String, Bool, [String: String]) -> Void = { _, _, _ in },
         onTitleSubmit: @escaping (String, Bool) -> Void = { _, _ in },
         dismiss: @escaping () -> Void = {}) {
        self.mode = mode
        self.originalTitle = title
        self.originalAutoTitle = autoTitle
        self.currentTitle = currentTitle
        self.resolveURL = resolveURL
        self.loadProperties = loadProperties
        self.onBrowserSubmit = onBrowserSubmit
        self.onTerminalSubmit = onTerminalSubmit
        self.onPluginSubmit = onPluginSubmit
        self.onTitleSubmit = onTitleSubmit
        self.dismiss = dismiss

        // An auto-titled tab leaves the field blank so the auto title shows as the
        // placeholder; a sticky (user-chosen) title is shown as the editable value.
        _titleText = State(initialValue: autoTitle ? "" : title)
        _propertyValues = State(initialValue: [:])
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
        case let .plugin(_, properties, values):
            _propertyValues = State(initialValue: AppPropertyFields.seed(properties, from: values))
            _urlText = State(initialValue: "")
            _dirText = State(initialValue: "")
            _commandText = State(initialValue: "")
            _autoOpen = State(initialValue: false)
            _autorun = State(initialValue: false)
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
                         link: currentURL.isEmpty || urlText == currentURL ? nil : ("Use current URL", { urlText = currentURL })) {
                    TextField(currentURL, text: $urlText)
                }
                Toggle("Auto-open", isOn: $autoOpen)

            case let .terminal(_, defaultDirectory, currentDirectory, _, _):
                fieldRow(label: "Initial working directory:",
                         link: currentDirectory.isEmpty || dirText == currentDirectory ? nil : ("Use current directory", { dirText = currentDirectory })) {
                    let shownDirectory = currentDirectory.isEmpty ? defaultDirectory : currentDirectory
                    PathField(placeholder: shownDirectory, text: $dirText, kind: .folder,
                              fallbackDirectory: shownDirectory)
                }
                fieldRow(label: "Command:", link: nil) {
                    TextField("", text: $commandText)
                }
                Toggle("Auto-run on open", isOn: $autorun)

            case let .plugin(app, properties, _):
                AppPropertyFields(app: app, properties: properties, values: $propertyValues,
                                  loadProperties: { await loadProperties(app, $0) })

            case .titleOnly:
                EmptyView()
            }

            HStack {
                Spacer()
                DialogButton(title: "Cancel", action: dismiss)
                DialogButton(title: "OK", isDefault: true, action: submit)
            }
        }
        .textFieldStyle(.roundedBorder)
        .onSubmit(submit)
        .padding(24)
        .frame(width: 480)
        .onAppear { titleFocused = true }
    }

    /// A labeled field row: the label with an optional trailing link, then the field below.
    private func fieldRow<Field: View>(label: String, link: (title: String, action: () -> Void)?,
                                       @ViewBuilder field: @escaping () -> Field) -> some View {
        EditFieldRow(label: label, link: link, field: field)
    }

    private var titleLinkVisible: Bool {
        !currentTitle.isEmpty && currentTitle != titleText
    }

    /// Resolve the title field into a final title and its auto-managed flag:
    /// - cleared   → empty + auto-managed (the tab reverts to auto-labeling; the empty
    ///               title shows the kind's default label via `Tab.displayTitle`)
    /// - edited    → the typed title, sticky (user-chosen)
    /// - unchanged → the original title, keeping whatever flag it had
    private func resolveTitle() -> (title: String, autoTitle: Bool) {
        let typed = titleText.trimmingCharacters(in: .whitespaces)
        if typed.isEmpty {
            return ("", true)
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
            let (title, autoTitle) = resolveTitle()
            onBrowserSubmit(resolved?.url, title, autoTitle, autoOpen)
            dismiss()

        case .terminal:
            let (title, autoTitle) = resolveTitle()
            let trimmedDir = dirText.trimmingCharacters(in: .whitespaces)
            // Store an absolute path so it round-trips regardless of the app's cwd; expand a
            // leading ~ the way the shell would.
            let initialDirectory = trimmedDir.isEmpty ? nil : (trimmedDir as NSString).expandingTildeInPath
            let trimmedCommand = commandText.trimmingCharacters(in: .whitespaces)
            onTerminalSubmit(title, initialDirectory, trimmedCommand.isEmpty ? nil : trimmedCommand,
                             autorun, autoTitle)
            dismiss()

        case let .plugin(_, properties, _):
            // A blank required field keeps the sheet open (mirrors the browser's invalid-URL guard).
            guard let args = AppPropertyFields.args(properties, from: propertyValues) else { return }
            let (title, autoTitle) = resolveTitle()
            onPluginSubmit(title, autoTitle, args)
            dismiss()

        case .titleOnly:
            let (title, autoTitle) = resolveTitle()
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
        title: "", autoTitle: true, currentTitle: "Terminal"
    )
}

#Preview("Plugin") {
    TabEditSheet(
        mode: .plugin(
            app: "notes",
            properties: [
                AppProperty(key: "file", label: "File", type: .file, placeholder: "notes.md",
                            required: true, help: "Markdown file to edit"),
                AppProperty(key: "watch", label: "Watch globs", type: .string,
                            placeholder: "ui/*.js"),
                AppProperty(key: "theme", label: "Theme", type: .enum,
                            options: [.init(value: "light", label: "Light"),
                                      .init(value: "dark", label: "Dark"),
                                      .init(value: "auto", label: "Auto")]),
                AppProperty(key: "readonly", label: "Read-only", type: .bool),
                AppProperty(key: "pack", label: "Pack", type: .enum),
                AppProperty(key: "time", label: "Time", type: .time),
                AppProperty(key: "background", label: "Background", type: .rgbColor),
                AppProperty(key: "tint", label: "Tint", type: .rgbaColor),
                AppProperty(key: "font", label: "Font", type: .font)
            ],
            values: ["file": "~/Projects/Deepscape/README.md", "readonly": "false",
                     "tint": "#3478f680", "font": "accent"]),
        title: "Docs", autoTitle: false, currentTitle: "notes",
        loadProperties: { _, _ in [.init(key: "pack", options: [.init(value: "landscapes", label: "Landscapes")])] })
}

#Preview("Title only") {
    TabEditSheet(mode: .titleOnly, title: "Group", autoTitle: false,
                 currentTitle: "Group")
}
