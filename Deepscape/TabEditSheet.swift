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
        /// A plugin (app) tab: Title plus a field per declared property, seeded from the
        /// surface's current `args`.
        case plugin(properties: [AppProperty], values: [String: String])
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
        case let .plugin(properties, values):
            // Seed each property from the surface's current arg, falling back to its default.
            var seeded: [String: String] = [:]
            for property in properties {
                seeded[property.key] = values[property.key] ?? property.default ?? ""
            }
            _propertyValues = State(initialValue: seeded)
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
                    TextField(currentDirectory.isEmpty ? defaultDirectory : currentDirectory, text: $dirText)
                }
                fieldRow(label: "Command:", link: nil) {
                    TextField("", text: $commandText)
                }
                Toggle("Auto-run on open", isOn: $autorun)

            case let .plugin(properties, _):
                ForEach(properties) { property in
                    propertyField(property)
                }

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

    /// A read/write binding for one property's value in `propertyValues`, treating a missing
    /// entry as the empty string so a `TextField`/`Picker` always has something to bind to.
    private func binding(for key: String) -> Binding<String> {
        Binding(
            get: { propertyValues[key] ?? "" },
            set: { propertyValues[key] = $0 }
        )
    }

    /// One editable field for a declared plugin property, chosen by its type. `bool` renders a
    /// toggle over the canonical "true"/"false" strings; `enum` a picker over its options; the
    /// rest a labeled text field (a `path`'s file-picking is deferred — it's a plain field).
    @ViewBuilder
    private func propertyField(_ property: AppProperty) -> some View {
        switch property.type {
        case .bool:
            VStack(alignment: .leading, spacing: 4) {
                Toggle(property.displayLabel, isOn: Binding(
                    get: { propertyValues[property.key] == "true" },
                    set: { propertyValues[property.key] = $0 ? "true" : "false" }
                ))
                helpText(property)
            }

        case .enum:
            fieldRow(label: property.displayLabel + ":", link: nil) {
                Picker("", selection: binding(for: property.key)) {
                    ForEach(property.options ?? [], id: \.self) { option in
                        Text(option).tag(option)
                    }
                }
                .labelsHidden()
                helpText(property)
            }

        case .string, .path, .number:
            fieldRow(label: property.displayLabel + ":", link: nil) {
                TextField(property.placeholder ?? "", text: binding(for: property.key))
                helpText(property)
            }
        }
    }

    /// A property's one-line hint, shown beneath its field; nothing when it declares none.
    @ViewBuilder
    private func helpText(_ property: AppProperty) -> some View {
        if let help = property.help, !help.isEmpty {
            Text(help)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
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

        case let .plugin(properties, _):
            // A blank required field keeps the sheet open (mirrors the browser's invalid-URL
            // guard). Path values expand a leading ~ so a typed "~/notes.md" round-trips.
            var args: [String: String] = [:]
            for property in properties {
                let raw = (propertyValues[property.key] ?? "").trimmingCharacters(in: .whitespaces)
                if property.required == true && raw.isEmpty { return }
                let value = property.type == .path && raw.hasPrefix("~")
                    ? (raw as NSString).expandingTildeInPath : raw
                // Drop empties so an unset optional arg doesn't reach the plugin as "".
                if !value.isEmpty { args[property.key] = value }
            }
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
            properties: [
                AppProperty(key: "file", label: "File", type: .path, placeholder: "notes.md",
                            required: true, help: "Markdown file to edit"),
                AppProperty(key: "watch", label: "Watch globs", type: .string,
                            placeholder: "ui/*.js"),
                AppProperty(key: "theme", label: "Theme", type: .enum,
                            options: ["light", "dark", "auto"]),
                AppProperty(key: "readonly", label: "Read-only", type: .bool)
            ],
            values: ["file": "~/Projects/Deepscape/README.md", "readonly": "false"]),
        title: "Docs", autoTitle: false, currentTitle: "notes")
}

#Preview("Title only") {
    TabEditSheet(mode: .titleOnly, title: "Group", autoTitle: false,
                 currentTitle: "Group")
}
