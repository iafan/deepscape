//
//  ReusableLayout+Outline.swift
//  Deepscape
//
//  A layout being saved as an outline: its splits, groups and tabs, and under each tab what it starts
//  with, editable as its file will have it.
//

import Foundation

extension ReusableLayout {
    /// `properties` are the settings an app declares; `apply` carries out an edit of the tab at a path.
    func outline(properties: (_ app: String) -> [AppProperty],
                 apply: @escaping (Edit, _ path: [Int]) -> Void) -> [OutlineNode] {
        func id(_ path: [Int], _ part: String) -> String { path.map(String.init).joined(separator: ".") + ":" + part }

        func pane(_ node: PaneConfig, _ path: [Int]) -> OutlineNode {
            let children = node.children.enumerated()
            switch node {
            case .surface:
                return tab(node, path)
            case .split(let split):
                return .split(id: id(path, "split"), orientation: split.orientation,
                              children: children.map { pane($1, path + [$0]) })
            case .group(let group):
                return .group(id: id(path, "group"), isToolbarHidden: group.toolbarHidden == true,
                              children: children.map { tab($1, path + [$0]) })
            }
        }

        func tab(_ node: PaneConfig, _ path: [Int]) -> OutlineNode {
            func row(_ label: String, _ value: OutlineValue) -> OutlineNode {
                OutlineNode(id: id(path, label), label: label, value: value)
            }
            var rows: [OutlineNode] = []
            let name: String
            switch node {
            case .surface(let surface):
                name = PaneBuilder.defaultTitle(forKind: surface.kind)
                rows = Self.values(of: surface, properties: properties) { apply($0, path) }.map(row)
            case .split, .group:
                name = PaneBuilder.defaultContainerTitle
                rows = [pane(node, path)]
            }
            let title = node.title ?? ""
            // The tab saved as a whole has no title: it's named after the project it's opened for.
            if !path.isEmpty {
                rows.insert(row("Title", .text(title, placeholder: name, set: { apply(.title($0), path) })), at: 0)
            }
            return .tab(id: id(path, "tab"), label: title.isEmpty ? name : title,
                        detail: title.isEmpty ? nil : name, children: rows)
        }

        return [pane(tree, [])]
    }

    private static func values(of surface: PaneConfig.SurfaceConfig, properties: (_ app: String) -> [AppProperty],
                               apply: @escaping (Edit) -> Void) -> [(String, OutlineValue)] {
        switch surface.content {
        case .terminal(let terminal):
            var rows: [(String, OutlineValue)] = [
                ("Directory", path(terminal.initialDir ?? terminal.currentDir ?? ".") { apply(.directory($0)) }),
                ("Command", .text(terminal.command ?? "", set: { apply(.command($0)) })),
                ("Auto-run", .toggle(terminal.autorun == true, set: { apply(.autorun($0)) })),
            ]
            if let steps = terminal.sendSequence { rows.append(("Types", .readOnly(SendStep.summary(steps)))) }
            return rows
        case .browser(let browser):
            let address = browser.rawURLString ?? surface.page ?? ""
            var rows: [(String, OutlineValue)] = [
                ("URL", isInProject(address: address) ? path(address) { apply(.address($0)) }
                    : .text(address, set: { apply(.address($0)) })),
            ]
            // A tab that isn't pinned always opens its page.
            if browser.rawURLString != nil || surface.page == nil {
                rows.append(("Auto-open", .toggle(browser.autoOpen == true, set: { apply(.autoOpen($0)) })))
            }
            return rows + (browser.injectScripts ?? []).map { ("Script", .readOnly($0.relativeString)) }
        case .plugin(let app):
            let declared = properties(app)
            let args = surface.args ?? [:]
            return declared.map { property in
                (property.displayLabel,
                 value(of: property, args[property.key]) { apply(.arg(key: property.key, value: $0)) })
            } + args.filter { arg in !arg.value.isEmpty && !declared.contains { $0.key == arg.key } }
                .sorted { $0.key < $1.key }
                .map { key, value in (key, .text(value, set: { apply(.arg(key: key, value: $0)) })) }
        case .new, .detachedPlaceholder:
            return []
        }
    }

    private static func value(of property: AppProperty, _ current: String?,
                              set: @escaping (String) -> Void) -> OutlineValue {
        let value = current ?? property.default ?? ""
        switch property.type {
        case .bool:
            return .toggle(value == "true", set: { set($0 ? "true" : "false") })
        case .enum where property.options != nil, .font:
            return .choice(value, options: property.choices.map { ($0.value, $0.label) }, set: set)
        case .file, .folder:
            return value.isEmpty ? .text(value, set: set) : path(value, set: set)
        default:
            return .text(value, set: set)
        }
    }

    /// A path to edit, with the project folder before it when it starts there.
    private static func path(_ path: String, set: @escaping (String) -> Void) -> OutlineValue {
        guard isInProject(path: path) else { return .text(path, set: set) }
        return .text(path == "." ? "" : path, prefix: "<root>/", set: set)
    }
}
