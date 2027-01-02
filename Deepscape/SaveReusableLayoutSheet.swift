//
//  SaveReusableLayoutSheet.swift
//  Deepscape
//
//  Saving a tab as a reusable layout: its name, the project folder its paths are relative to, which
//  of its ports each tab made from it gets for itself, and an outline of everything in it, to edit. A
//  dumb view over a `Form`; the host (`WindowController.saveReusableLayout`) keeps the choices.
//

import SwiftUI

struct SaveReusableLayoutSheet: View {
    struct Port: Identifiable {
        let number: Int
        /// The name that takes the port's place, when each tab has its own; nil when it stays.
        let name: String?
        var id: Int { number }
    }

    /// What the dialog shows for the current choices.
    struct Form {
        /// The project folder, as shown; empty when none is chosen.
        var folder = ""
        var ports: [Port] = []
        /// The layout as the file will hold it, its values editable.
        var nodes: [OutlineNode] = []
        /// Whether a layout with the chosen name exists.
        var replaces = false
    }

    let form: (_ name: String) -> Form
    let onChooseFolder: (_ path: String) -> Void
    let onSetOwn: (_ isOwn: Bool, _ port: Int) -> Void
    /// Called when a text in the outline has been edited.
    let onEndEditing: () -> Void
    /// Saves, and returns what went wrong, if anything.
    let onSave: (_ name: String) -> String?
    let dismiss: () -> Void

    @State private var name: String
    @State private var problem: String?
    /// Bumped on each change the host keeps, to ask it for the form again.
    @State private var revision = 0
    @State private var collapsed: Set<String> = []
    @FocusState private var nameFocused: Bool

    init(name: String, form: @escaping (String) -> Form, onChooseFolder: @escaping (String) -> Void = { _ in },
         onSetOwn: @escaping (Bool, Int) -> Void = { _, _ in }, onEndEditing: @escaping () -> Void = {},
         onSave: @escaping (String) -> String? = { _ in nil }, dismiss: @escaping () -> Void = {}) {
        self.form = form
        self.onChooseFolder = onChooseFolder
        self.onSetOwn = onSetOwn
        self.onEndEditing = onEndEditing
        self.onSave = onSave
        self.dismiss = dismiss
        _name = State(initialValue: name)
    }

    var body: some View {
        // Read so that a change kept by the host redraws the form.
        let _ = revision
        let form = form(name)
        let isComplete = !name.trimmingCharacters(in: .whitespaces).isEmpty && !form.folder.isEmpty
        VStack(alignment: .leading, spacing: 16) {
            EditFieldRow(label: "Name:") {
                TextField("", text: $name)
                    .singleLineInput($name)
                    .focused($nameFocused)
            }
            projectFolder(form.folder)
            if !form.ports.isEmpty { ports(form.ports) }
            contents(form.nodes)
            if let problem { caption(problem).foregroundStyle(.red) }
            HStack {
                Spacer()
                DialogButton(title: "Cancel", action: dismiss)
                DialogButton(title: form.replaces ? "Replace" : "Save", isDefault: true) { save(isComplete) }
                    .disabled(!isComplete)
            }
        }
        .textFieldStyle(.roundedBorder)
        .onSubmit { save(isComplete) }
        .padding(24)
        .frame(width: 640)
        .onAppear { nameFocused = true }
    }

    private func contents(_ nodes: [OutlineNode]) -> some View {
        EditFieldRow(label: "Saved in the layout:") {
            OutlineTree(nodes: nodes, collapsed: $collapsed, valueWidth: 320,
                        onEdit: { revision += 1 }, onEndEditing: { onEndEditing(); revision += 1 })
                // A list has no height of its own. It keeps that of all its rows as some collapse, so
                // that the dialog doesn't change size under the pointer.
                .frame(height: min(CGFloat(nodes.reduce(0) { $0 + $1.rowCount }) * 28 + 16, 400))
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.05)))
        }
    }

    private func projectFolder(_ folder: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Group {
                if folder.isEmpty {
                    Text("Choose the project root folder, so that paths can be saved relative to it.")
                } else {
                    let path = Text(verbatim: Self.unbrokenHome(folder)).bold()
                    Text("Paths are calculated assuming project root folder is \(path).")
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            Button("Choose folder\u{2026}") {
                PathField.pick(.folder, startingIn: PathField.absoluteURL(folder)) {
                    onChooseFolder($0)
                    revision += 1
                }
            }
            .fixedSize()
        }
    }

    /// `folder` for showing in a sentence: a word joiner keeps a line from ending at "~/".
    private static func unbrokenHome(_ folder: String) -> String {
        folder.hasPrefix("~/") ? "~\u{2060}/\u{2060}" + folder.dropFirst(2) : folder
    }

    /// Each port with a box to give each tab its own, and then the name that takes its place.
    private func ports(_ ports: [Port]) -> some View {
        EditFieldRow(label: "Map ports automatically:") {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 6) {
                ForEach(ports) { port in
                    GridRow {
                        Toggle(isOn: Binding(
                            get: { port.name != nil }, set: { onSetOwn($0, port.number); revision += 1 }
                        )) {
                            Text(verbatim: String(port.number))
                        }
                        // Takes its space while it's empty, so that checking a box moves nothing.
                        Text(verbatim: port.name.map { "\u{2192} " + $0 } ?? " ")
                            .foregroundStyle(.secondary)
                    }
                    .font(.system(size: 12, design: .monospaced))
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.05)))
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func save(_ isComplete: Bool) {
        guard isComplete else { return }
        problem = onSave(name)
        if problem == nil { dismiss() }
    }
}

#Preview("Ports and paths") {
    SaveReusableLayoutSheet(name: "Website", form: { _ in
        .init(folder: "~/Projects/site",
              ports: [.init(number: 4001, name: "DS_PORT_BASE"), .init(number: 8080, name: nil)],
              nodes: [OutlineNode(id: "s", label: "Split · Horizontal", icon: .symbol("rectangle.split.2x1"),
                                  detail: "2 panes", children: [
                  OutlineNode(id: "a", label: "Site", icon: .symbol("capsule"), detail: "Browser", children: [
                      OutlineNode(id: "a.url", label: "URL",
                                  value: .text("http://localhost:{{DS_PORT_BASE}}/", set: { _ in })),
                      OutlineNode(id: "a.open", label: "Auto-open", value: .toggle(true, set: { _ in })),
                  ]),
                  OutlineNode(id: "b", label: "Server", icon: .symbol("capsule"), detail: "Terminal", children: [
                      OutlineNode(id: "b.dir", label: "Directory",
                                  value: .text("web", prefix: "<root>/", set: { _ in })),
                      OutlineNode(id: "b.command", label: "Command",
                                  value: .text("npm run dev -- --port $DS_PORT_BASE", set: { _ in })),
                  ]),
              ])], replaces: true)
    })
}

#Preview("No folder") {
    SaveReusableLayoutSheet(name: "Reading", form: { _ in
        .init(nodes: [OutlineNode(id: "a", label: "News", icon: .symbol("capsule"), detail: "Browser")])
    })
}
