//
//  AutomationCommand+Tabs.swift
//  Deepscape
//
//  The automation commands that act on one tab.
//

import Foundation

extension AutomationCommand {
    /// Selects `tab` and every tab around it, without raising its window.
    static func selectTab(_ parameters: [String: Any], _ session: AutomationSession) throws -> [String: Any] {
        let (controller, group, tab) = try session.findTab(parameters)
        controller.focusGroup(group, selectTab: tab.id)
        return [:]
    }

    /// Moves `tab` into `group` as a drag to its tab bar would: `index` is the gap it's dropped
    /// into, counted before the tab leaves its old place; without one it goes to the end.
    static func moveTab(_ parameters: [String: Any], _ session: AutomationSession) throws -> [String: Any] {
        let (_, _, tab) = try session.findTab(parameters)
        let (destination, group) = try session.findGroup(parameters)
        let index = try parameters["index"].map { value in
            guard let index = value as? Int, index >= 0 else {
                throw AutomationError(code: "bad-index", message: "“index” must be a whole number from 0")
            }
            return index
        }
        guard TabDragSession.canDrop(tabID: tab.id, into: group) else {
            throw AutomationError(code: "not-allowed",
                                  message: "a tab can’t move into a group inside itself, or a tab with its own "
                                      + "ports or file into another such tab")
        }
        TabDragSession.drop(tabID: tab.id, into: group, at: index ?? group.tabs.count, in: destination)
        return ["group": group.id.uuidString,
                "index": group.tabs.firstIndex { $0.id == tab.id } ?? -1]
    }

    /// Changes the properties of `tab` that the Edit dialog has, without selecting it. Returns them
    /// all, so a request that names none just reads them.
    static func editTab(_ parameters: [String: Any], _ session: AutomationSession) throws -> [String: Any] {
        let (controller, group, tab) = try session.findTab(parameters)
        return try AutomationTabEdit.edit(tab, in: group, controller, parameters)
    }

    /// Closes `tab` as Close Tab on its menu would, so one holding a layout may ask the user first.
    /// `status` is `closed`, `asking`, or what closing the last tab led to: `cleared` when a New
    /// Tab took its place, `window-closed` when the window went with it.
    static func closeTab(_ parameters: [String: Any], _ session: AutomationSession) throws -> [String: Any] {
        let (controller, group, tab) = try session.findTab(parameters)
        guard let window = controller.window else { throw AutomationError.notFound("tab", tab.id.uuidString) }
        let newTabs = Set(controller.allTabs.filter(\.isNewTab).map(\.id))
        guard try requestClose(in: window, { controller.requestCloseTab(id: tab.id, in: group) }) else {
            return ["status": "asking"]
        }
        guard WindowManager.shared.windows.contains(window) else { return ["status": "window-closed"] }
        let replaced = controller.allTabs.contains { $0.isNewTab && !newTabs.contains($0.id) }
        return ["status": replaced ? "cleared" : "closed"]
    }
}
