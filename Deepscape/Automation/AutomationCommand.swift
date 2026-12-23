//
//  AutomationCommand.swift
//  Deepscape
//
//  What an allowed program can ask for over the automation socket. Each command runs the code
//  its counterpart in the UI does. Ids are the live objects' own: a window's is its config `id`,
//  while tabs' and groups' last until Deepscape quits.
//
//  Private browsing is out of reach: a privacy window is left out, and a privacy tab in a regular
//  window appears only as `{"private": true}`, which keeps the positions of the tabs around it.
//

import AppKit

struct AutomationError: Error {
    let code: String
    let message: String
}

enum AutomationCommand: String {
    case tree
    case openLayout = "open-layout"
    case selectTab = "select-tab"
    case moveTab = "move-tab"
    case closeWindow = "close-window"

    func run(_ parameters: [String: Any]) throws -> [String: Any] {
        switch self {
        case .tree: return AutomationTree.describe()
        case .openLayout: return try Self.openLayout(parameters)
        case .selectTab: return try Self.selectTab(parameters)
        case .moveTab: return try Self.moveTab(parameters)
        case .closeWindow: return try Self.closeWindow(parameters)
        }
    }

    // MARK: - Commands

    /// Opens `layout` (a window or tab layout, as exported) as new windows, or as a new tab at
    /// the end of `group`. Relative paths in it start at `baseDir`, else the home folder.
    private static func openLayout(_ parameters: [String: Any]) throws -> [String: Any] {
        guard let layout = parameters["layout"] as? [String: Any],
              let data = try? JSONSerialization.data(withJSONObject: layout),
              let file = LayoutFile.decode(from: data, baseDir: parameters["baseDir"] as? String ?? NSHomeDirectory())
        else { throw AutomationError(code: "bad-layout", message: "“layout” must be a window or tab layout") }

        if parameters["group"] != nil {
            let (controller, group) = try findGroup(parameters)
            guard let content = file.asTabContent else {
                throw AutomationError(code: "bad-layout", message: "the layout has no windows")
            }
            controller.addTab(with: content, to: group)
            return ["tab": group.tabs.last?.id.uuidString ?? ""]
        }
        let ids = WindowController.openAsNewWindows(file.asWindows).map(\.windowID.uuidString)
        return ["windows": ids]
    }

    /// Selects `tab` and every tab around it, without raising its window.
    private static func selectTab(_ parameters: [String: Any]) throws -> [String: Any] {
        let (controller, group, tab) = try findTab(parameters)
        controller.focusGroup(group, selectTab: tab.id)
        return [:]
    }

    /// Moves `tab` into `group` as a drag to its tab bar would: `index` is the gap it's dropped
    /// into, counted before the tab leaves its old place; without one it goes to the end.
    private static func moveTab(_ parameters: [String: Any]) throws -> [String: Any] {
        let (_, _, tab) = try findTab(parameters)
        let (destination, group) = try findGroup(parameters)
        let index = try parameters["index"].map { value in
            guard let index = value as? Int, index >= 0 else {
                throw AutomationError(code: "bad-index", message: "“index” must be a whole number from 0")
            }
            return index
        }
        guard TabDragSession.canDrop(tabID: tab.id, into: group) else {
            throw AutomationError(code: "not-allowed", message: "a tab can’t move into a group inside itself")
        }
        TabDragSession.drop(tabID: tab.id, into: group, at: index ?? group.tabs.count, in: destination)
        return ["group": group.id.uuidString,
                "index": group.tabs.firstIndex { $0.id == tab.id } ?? -1]
    }

    /// Closes `window` as its close button would, so it may ask the user first, or keep the
    /// window open on a New Tab. `status` says which: `closed`, `asking` or `cleared`.
    private static func closeWindow(_ parameters: [String: Any]) throws -> [String: Any] {
        let id = parameters["window"] as? String
        guard let controller = reachableWindows.first(where: { $0.windowID.uuidString == id }),
              let window = controller.window else { throw notFound("window", id) }
        guard !controller.allTabs.contains(where: \.isPrivate) else {
            throw AutomationError(code: "not-allowed", message: "the window holds a privacy tab")
        }
        guard window.attachedSheet == nil else {
            throw AutomationError(code: "busy", message: "the window is showing a dialog")
        }
        controller.requestWindowClose()
        if window.attachedSheet != nil { return ["status": "asking"] }
        return ["status": WindowManager.shared.windows.contains(window) ? "cleared" : "closed"]
    }

    // MARK: - Lookup

    /// Open windows, except privacy windows.
    static var reachableWindows: [WindowController] {
        let controllers = WindowController.allControllers
        return WindowManager.shared.windows.compactMap { window in
            controllers.first { $0.window === window && !$0.isPrivacy }
        }
    }

    private static func findGroup(_ parameters: [String: Any]) throws -> (WindowController, TabGroup) {
        let id = parameters["group"] as? String
        for controller in reachableWindows {
            if let group = controller.rootPane.allGroups.first(where: { $0.id.uuidString == id }) {
                return (controller, group)
            }
        }
        throw notFound("group", id)
    }

    private static func findTab(_ parameters: [String: Any]) throws -> (WindowController, TabGroup, Tab) {
        let id = parameters["tab"] as? String
        for controller in reachableWindows {
            for group in controller.rootPane.allGroups {
                guard let tab = group.tabs.first(where: { $0.id.uuidString == id }) else { continue }
                guard !tab.subtreeTabs.contains(where: \.isPrivate) else {
                    // `tree` never lists a privacy tab's id, so asking for one doesn't confirm it.
                    if tab.isPrivate { throw notFound("tab", id) }
                    throw AutomationError(code: "not-allowed", message: "the tab holds a privacy tab")
                }
                return (controller, group, tab)
            }
        }
        throw notFound("tab", id)
    }

    private static func notFound(_ kind: String, _ id: String?) -> AutomationError {
        AutomationError(code: "not-found", message: id.map { "no \(kind) with id \($0)" } ?? "“\(kind)” is missing")
    }
}

extension Tab {
    /// Whether the tab itself shows a privacy-mode page (a tab keeps its profile when moved to a
    /// regular window).
    var isPrivate: Bool { surface?.profileKind == .privacy }
}
