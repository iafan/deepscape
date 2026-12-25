//
//  AutomationCommand+Lookup.swift
//  Deepscape
//
//  What the automation commands share: finding the window, group or tab a request names, and closing
//  one. Commands find their targets only here, which is what keeps private browsing out of reach.
//

import AppKit

extension AutomationCommand {
    /// Open windows, except privacy windows.
    static var reachableWindows: [WindowController] {
        let controllers = WindowController.allControllers
        return WindowManager.shared.windows.compactMap { window in
            controllers.first { $0.window === window && !$0.isPrivacy }
        }
    }

    static func findWindow(_ parameters: [String: Any]) throws -> (WindowController, NSWindow) {
        let id = parameters["window"] as? String
        guard let controller = reachableWindows.first(where: { $0.windowID.uuidString == id }),
              let window = controller.window else { throw notFound("window", id) }
        guard !controller.allTabs.contains(where: \.isPrivate) else {
            throw AutomationError(code: "not-allowed", message: "the window holds a privacy tab")
        }
        return (controller, window)
    }

    static func findGroup(_ parameters: [String: Any]) throws -> (WindowController, TabGroup) {
        let id = parameters["group"] as? String
        for controller in reachableWindows {
            if let group = controller.rootPane.allGroups.first(where: { $0.id.uuidString == id }) {
                return (controller, group)
            }
        }
        throw notFound("group", id)
    }

    static func findTab(_ parameters: [String: Any]) throws -> (WindowController, TabGroup, Tab) {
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

    static func notFound(_ kind: String, _ id: String?) -> AutomationError {
        AutomationError(code: "not-found", message: id.map { "no \(kind) with id \($0)" } ?? "“\(kind)” is missing")
    }

    // MARK: - Closing

    /// Runs `close`, which may ask the user in a sheet on `window`; false when it did. A sheet
    /// already there would swallow the question, so it's refused.
    static func requestClose(in window: NSWindow, _ close: () -> Void) throws -> Bool {
        guard window.attachedSheet == nil else {
            throw AutomationError(code: "busy", message: "the window is showing a dialog")
        }
        close()
        return window.attachedSheet == nil
    }
}

extension Tab {
    /// Whether the tab itself shows a privacy-mode page (a tab keeps its profile when moved to a
    /// regular window).
    var isPrivate: Bool { surface?.profileKind == .privacy }
}
