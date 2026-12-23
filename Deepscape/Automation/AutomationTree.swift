//
//  AutomationTree.swift
//  Deepscape
//
//  The `tree` command's result: every reachable window's groups, splits and tabs as JSON.
//

import AppKit

enum AutomationTree {
    static func describe() -> [String: Any] {
        let frontmost = WindowController.frontmost
        return [
            "build": BuildInfo.build,
            "windows": AutomationCommand.reachableWindows.map { controller -> [String: Any] in
                [
                    "id": controller.windowID.uuidString,
                    "title": controller.window?.title ?? "",
                    "frontmost": controller === frontmost,
                    "activeGroup": controller.activeGroup.id.uuidString,
                    "content": node(controller.rootPane, in: controller),
                ]
            },
        ]
    }

    private static func node(_ pane: PaneNode, in controller: WindowController) -> [String: Any] {
        switch pane {
        case .surface(let surface):
            var node: [String: Any] = ["type": "surface", "kind": kind(surface.app)]
            if case .plugin(let name) = surface.content { node["app"] = name }
            node["url"] = controller.liveURL(of: surface)?.absoluteString
            return node
        case .split(let split):
            return ["type": "split", "orientation": split.orientation.rawValue,
                    "children": split.children.map { node($0, in: controller) }]
        case .group(let group):
            return ["type": "group", "id": group.id.uuidString,
                    "tabs": group.tabs.map { tab($0, in: group, controller) }]
        }
    }

    private static func tab(_ tab: Tab, in group: TabGroup, _ controller: WindowController) -> [String: Any] {
        guard !tab.isPrivate else { return ["private": true] }
        return ["id": tab.id.uuidString, "title": tab.displayTitle,
                "selected": tab.id == group.selectedTabID,
                "content": node(tab.pane, in: controller)]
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
