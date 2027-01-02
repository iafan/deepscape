//
//  OutlineTree.swift
//  Deepscape
//
//  An outline of nested rows, all expanded at first, with an optional second column of values that
//  can be edited in place. Dumb: the host supplies the rows and carries out what's done to them. Used
//  by the Layout Tree window (one column) and the Save as Reusable dialog (two).
//

import AppKit
import SwiftUI

/// One immutable row and its subtree. Ids that stay the same as the host rebuilds its rows keep the
/// rows' expansion and a field's focus.
struct OutlineNode: Identifiable {
    enum Icon {
        case symbol(String)
        /// `AppGlyph`, which is a drawing of its own rather than an SF Symbol.
        case app
    }

    let id: String
    let label: String
    /// nil for a property of the row above, whose label then shows in the secondary color.
    var icon: Icon? = nil
    /// A note on the row: at its end, or in the second column.
    var detail: String? = nil
    /// Optional SF Symbol shown right after the label (e.g. a group's hidden-toolbar mark).
    var badge: String? = nil
    var accented = false
    /// What the second column shows in place of `detail`.
    var value: OutlineValue? = nil
    var children: [OutlineNode] = []
    /// Row action, when the row is clickable.
    var activate: (() -> Void)? = nil
    /// Builds the row's context menu on right/control-click.
    var menu: (() -> NSMenu?)? = nil

    /// The number of rows in this subtree, all expanded.
    var rowCount: Int { 1 + children.reduce(0) { $0 + $1.rowCount } }
}

/// A value in the second column, with what to do when the user changes it.
enum OutlineValue {
    /// Text that can only be read.
    case readOnly(String)
    /// `prefix` is a fixed beginning shown before the text, which isn't part of it.
    case text(String, prefix: String? = nil, placeholder: String = "", set: (String) -> Void)
    case toggle(Bool, set: (Bool) -> Void)
    case choice(String, options: [(value: String, label: String)], set: (String) -> Void)
}

struct OutlineTree: View {
    struct Colors {
        var text: Color = .primary
        var secondary: Color = .secondary
        var accent: Color = .accentColor
    }

    let nodes: [OutlineNode]
    /// Ids of the rows the user has collapsed.
    @Binding var collapsed: Set<String>
    var colors = Colors()
    /// The width of the second column; nil for a tree without one.
    var valueWidth: CGFloat? = nil
    /// Called after a value was set.
    var onEdit: () -> Void = {}
    /// Called when a text field is left.
    var onEndEditing: () -> Void = {}

    var body: some View {
        List {
            // Explicit DisclosureGroups (rather than List's `children:`) so the tree starts fully
            // expanded; `collapsed` tracks the user's collapses.
            ForEach(nodes) { OutlineRow(node: $0, tree: self) }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
    }

    fileprivate func isExpanded(_ id: String) -> Binding<Bool> {
        Binding(get: { !collapsed.contains(id) },
                set: { if $0 { collapsed.remove(id) } else { collapsed.insert(id) } })
    }
}

/// One row and (recursively) its subtree. A node with children is a `DisclosureGroup`.
private struct OutlineRow: View {
    let node: OutlineNode
    let tree: OutlineTree

    var body: some View {
        if node.children.isEmpty {
            row
        } else {
            DisclosureGroup(isExpanded: tree.isExpanded(node.id)) {
                ForEach(node.children) { OutlineRow(node: $0, tree: tree) }
            } label: {
                row
            }
        }
    }

    @ViewBuilder private var row: some View {
        if let activate = node.activate {
            Button(action: activate) { content }
                .buttonStyle(.plain)
                .pointingHandOnHover()
        } else {
            content
        }
    }

    private var content: some View {
        HStack(spacing: 6) {
            icon
            Text(node.label)
                .foregroundStyle(node.accented ? tree.colors.accent
                    : node.icon == nil ? tree.colors.secondary : tree.colors.text)
                .lineLimit(1)
            if let badge = node.badge {
                Image(systemName: badge)
                    .font(.caption)
                    .foregroundStyle(tree.colors.secondary)
            }
            Spacer(minLength: 4)
            if let width = tree.valueWidth {
                // Rows end at the same edge however deep they are, which lines the column up.
                second.frame(width: width, alignment: .leading)
            } else {
                detail
            }
        }
        .contentShape(Rectangle())
        // The catcher passes left-clicks and hover through, so the row's button still works.
        .overlay { if let menu = node.menu { RightClickCatcher(menu: menu) } }
    }

    @ViewBuilder private var icon: some View {
        if let icon = node.icon {
            Group {
                switch icon {
                case .symbol(let name): Image(systemName: name)
                case .app: AppGlyph(size: 13)
                }
            }
            .foregroundStyle(node.accented ? tree.colors.accent : tree.colors.secondary)
            .frame(width: 18)
        }
    }

    @ViewBuilder private var second: some View {
        if let value = node.value {
            OutlineValueView(value: value, colors: tree.colors, onEdit: tree.onEdit, onEndEditing: tree.onEndEditing)
        } else {
            detail
        }
    }

    @ViewBuilder private var detail: some View {
        if let detail = node.detail {
            Text(detail)
                .font(.caption)
                .foregroundStyle(tree.colors.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }
}

private struct OutlineValueView: View {
    let value: OutlineValue
    let colors: OutlineTree.Colors
    let onEdit: () -> Void
    let onEndEditing: () -> Void

    @FocusState private var isFocused: Bool

    private static let font = Font.system(size: 11, design: .monospaced)

    var body: some View {
        switch value {
        case .readOnly(let text):
            Text(verbatim: text)
                .font(Self.font)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .help(text)
        case .text(let text, let prefix, let placeholder, let set):
            let binding = Binding(get: { text }, set: { set($0); onEdit() })
            HStack(spacing: 0) {
                if let prefix {
                    Text(verbatim: prefix).foregroundStyle(colors.secondary)
                }
                TextField(placeholder, text: binding)
                    .textFieldStyle(.plain)
                    // Joining a pasted script's lines would make it a different command.
                    .singleLineInput(binding, keeping: .firstLine)
                    .focused($isFocused)
                    .onChange(of: isFocused) { _, focused in if !focused { onEndEditing() } }
            }
            .font(Self.font)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 5).fill(colors.text.opacity(0.07)))
        case .toggle(let isOn, let set):
            Toggle("", isOn: Binding(get: { isOn }, set: { set($0); onEdit() }))
                .labelsHidden()
        case .choice(let current, let options, let set):
            Picker("", selection: Binding(get: { current }, set: { set($0); onEdit() })) {
                ForEach(options, id: \.value) { Text($0.label).tag($0.value) }
                // A picker needs a tag for its selection, even one that's not among the options.
                if !options.contains(where: { $0.value == current }) { Text(current).tag(current) }
            }
            .labelsHidden()
            .controlSize(.small)
            .fixedSize()
        }
    }
}

#Preview("Two columns") {
    @Previewable @State var collapsed: Set<String> = []
    OutlineTree(nodes: [
        OutlineNode(id: "s", label: "Split · Horizontal", icon: .symbol("rectangle.split.2x1"),
                    detail: "2 panes", children: [
            OutlineNode(id: "a", label: "Server", icon: .symbol("capsule"), detail: "Terminal", children: [
                OutlineNode(id: "a.dir", label: "Directory", value: .text("web", prefix: "<root>/", set: { _ in })),
                OutlineNode(id: "a.command", label: "Command", value: .text("npm run dev", set: { _ in })),
                OutlineNode(id: "a.run", label: "Auto-run", value: .toggle(true, set: { _ in })),
                OutlineNode(id: "a.types", label: "Types", value: .readOnly("git status [enter]")),
            ]),
        ]),
    ], collapsed: $collapsed, valueWidth: 300)
    .frame(width: 560, height: 260)
}
