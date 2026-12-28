//
//  AutomationTree.swift
//  Deepscape
//
//  The `tree` command's result: every reachable window's groups, splits and tabs as JSON.
//

import AppKit

enum AutomationTree {
    static func describe(_ session: AutomationSession) -> [String: Any] {
        let frontmost = WindowController.frontmost
        return [
            "build": BuildInfo.build,
            "windows": session.reachableWindows.map { controller -> [String: Any] in
                var window: [String: Any] = [
                    "id": controller.windowID.uuidString,
                    "title": controller.window?.title ?? "",
                    "frontmost": controller === frontmost,
                    "activeGroup": controller.activeGroup.id.uuidString,
                    "content": node(controller.rootPane, in: controller, session),
                ]
                if controller.isPrivacy { window["private"] = true }
                return window
            },
        ]
    }

    private static func node(_ pane: PaneNode, in controller: WindowController,
                             _ session: AutomationSession) -> [String: Any] {
        switch pane {
        case .surface(let surface):
            // A split's bare surface; `tab` answers for one that has a tab.
            guard session.reaches(surface) else { return ["private": true] }
            var node: [String: Any] = ["type": "surface", "kind": kind(surface.app)]
            if case .plugin(let name) = surface.content { node["app"] = name }
            node["url"] = controller.liveURL(of: surface)?.absoluteString
            return node
        case .split(let split):
            return ["type": "split", "id": split.id.uuidString,
                    "orientation": split.orientation.rawValue, "ratios": split.ratios,
                    "children": split.children.map { node($0, in: controller, session) }]
        case .group(let group):
            return ["type": "group", "id": group.id.uuidString,
                    "tabs": group.tabs.map { tab($0, in: group, controller, session) }]
        }
    }

    private static func tab(_ tab: Tab, in group: TabGroup, _ controller: WindowController,
                            _ session: AutomationSession) -> [String: Any] {
        if let surface = tab.surface, !session.reaches(surface) { return ["private": true] }
        var result: [String: Any] = [
            "id": tab.id.uuidString,
            "title": tab.displayTitle,
            "selected": tab.id == group.selectedTabID,
            "content": node(tab.pane, in: controller, session),
        ]
        if tab.surface?.profileKind.isPrivate == true { result["private"] = true }
        return result
    }

    private static func kind(_ app: TabApp) -> String {
        switch app {
        case .new: return "new"
        case .browser: return "browser"
        case .terminal: return "terminal"
        case .plugin: return "app"
        case .detachedPlaceholder: return "detached"
        }
    }
}
