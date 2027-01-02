//
//  SaveReusableLayoutSheet.swift
//  Deepscape
//
//  Saving a tab as a reusable layout: its name, the project folder its paths are relative to, and
//  which of its ports each tab made from it gets for itself. A dumb view over a `Form`; the host
//  (`WindowController.saveReusableLayout`) works out what the choices mean.
//

import SwiftUI

struct SaveReusableLayoutSheet: View {
    struct Port: Identifiable {
        let number: Int
        /// The variable a command gets the port from, when each tab has its own in its place.
        let variable: String?
        /// Whether a command uses that variable.
        let isPassedOn: Bool
        var id: Int { number }
    }

    struct Command: Identifiable {
        let id: Int
        let title: String
        let text: String
    }

    /// What the dialog shows for the current choices.
    struct Form {
        var ports: [Port] = []
        var commands: [Command] = []
        /// Paths and commands every tab made from the layout will share.
        var fixedPaths: [String] = []
        /// Whether a layout with the chosen name exists.
        var replaces = false
    }

    let form: (_ name: String, _ folder: String) -> Form
    let onSetOwn: (_ isOwn: Bool, _ port: Int) -> Void
    let onEditCommand: (_ id: Int, _ text: String) -> Void
    /// Saves, and returns what went wrong, if anything.
    let onSave: (_ name: String, _ folder: String) -> String?
    let dismiss: () -> Void

    @State private var name: String
    @State private var folder: String
    @State private var problem: String?
    /// Bumped on each change the host keeps, to ask it for the form again.
    @State private var revision = 0
    @FocusState private var nameFocused: Bool

    init(name: String, folder: String, form: @escaping (String, String) -> Form,
         onSetOwn: @escaping (Bool, Int) -> Void = { _, _ in },
         onEditCommand: @escaping (Int, String) -> Void = { _, _ in },
         onSave: @escaping (String, String) -> String? = { _, _ in nil },
         dismiss: @escaping () -> Void = {}) {
        self.form = form
        self.onSetOwn = onSetOwn
        self.onEditCommand = onEditCommand
        self.onSave = onSave
        self.dismiss = dismiss
        _name = State(initialValue: name)
        _folder = State(initialValue: folder)
    }

    private var isComplete: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && !folder.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        // Read so that a change kept by the host redraws the form.
        let _ = revision
        let form = form(name, folder)
        VStack(alignment: .leading, spacing: 16) {
            EditFieldRow(label: "Name:") {
                TextField("", text: $name)
                    .singleLineInput($name)
                    .focused($nameFocused)
            }
            EditFieldRow(label: "Project folder:") {
                PathField(placeholder: "~/Projects/site", text: $folder, kind: .folder)
                caption("Paths in this folder will point into the folder you choose when you open the layout.")
            }
            if !form.fixedPaths.isEmpty { fixedPaths(form.fixedPaths) }
            if !form.ports.isEmpty { ports(form.ports) }
            if !form.ports.isEmpty, !form.commands.isEmpty { commands(form.commands) }
            if let problem { caption(problem).foregroundStyle(.red) }
            HStack {
                if form.replaces { caption("Replaces the layout with this name.") }
                Spacer()
                DialogButton(title: "Cancel", action: dismiss)
                DialogButton(title: form.replaces ? "Replace" : "Save", isDefault: true, action: save)
                    .disabled(!isComplete)
            }
        }
        .textFieldStyle(.roundedBorder)
        .onSubmit(save)
        .padding(24)
        .frame(width: 480)
        .onAppear { nameFocused = true }
    }

    private func fixedPaths(_ paths: [String]) -> some View {
        EditFieldRow(label: "Stays the same in every project:") {
            ForEach(paths, id: \.self) { path in
                Text(path)
                    .font(.system(size: 11, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(path)
            }
        }
    }

    private func ports(_ ports: [Port]) -> some View {
        EditFieldRow(label: "Ports:") {
            ForEach(ports) { port in
                Toggle(isOn: Binding(get: { port.variable != nil }, set: { onSetOwn($0, port.number); revision += 1 })) {
                    Text(verbatim: "Replace \(port.number) with a free port in each project")
                }
                if let variable = port.variable, !port.isPassedOn {
                    caption("No command uses this port yet. Add \(variable) to the one that starts the server, "
                        + "for example: npm run dev -- --port \(variable)")
                }
            }
        }
    }

    private func commands(_ commands: [Command]) -> some View {
        EditFieldRow(label: "Commands:") {
            ForEach(commands) { command in
                HStack {
                    Text(command.title)
                        .lineLimit(1)
                        .frame(width: 110, alignment: .leading)
                    TextField("", text: Binding(get: { command.text },
                                                set: { onEditCommand(command.id, $0); revision += 1 }))
                        .font(.system(size: 12, design: .monospaced))
                }
            }
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func save() {
        guard isComplete else { return }
        problem = onSave(name, folder)
        if problem == nil { dismiss() }
    }
}

#Preview("Ports and paths") {
    SaveReusableLayoutSheet(name: "Website", folder: "~/Projects/site", form: { _, _ in
        .init(ports: [.init(number: 4001, variable: "$DS_PORT_BASE", isPassedOn: true),
                      .init(number: 5173, variable: "$DS_PORT_1", isPassedOn: false),
                      .init(number: 8080, variable: nil, isPassedOn: false)],
              commands: [.init(id: 0, title: "Server", text: "npm run dev -- --port $DS_PORT_BASE"),
                         .init(id: 1, title: "Claude", text: "claude")],
              fixedPaths: ["/Users/me/Notes/todo.md"], replaces: true)
    })
}

#Preview("Nothing to settle") {
    SaveReusableLayoutSheet(name: "Shader Sun", folder: "", form: { _, _ in .init() })
}
