//
//  AutomationCommand+Windows.swift
//  Deepscape
//
//  The automation commands that open and close windows. `open-layout` is here though it can also
//  add a tab.
//

import Foundation

extension AutomationCommand {
    /// Opens `layout` (a window or tab layout, as exported) as new windows, or as a new tab at
    /// the end of `group`. Relative paths in it start at `baseDir`, else the home folder.
    static func openLayout(_ parameters: [String: Any]) throws -> [String: Any] {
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

    /// Closes `window` as its close button would, so it may ask the user first, or keep the
    /// window open on a New Tab. `status` says which: `closed`, `asking` or `cleared`.
    static func closeWindow(_ parameters: [String: Any]) throws -> [String: Any] {
        let (controller, window) = try findWindow(parameters)
        guard try requestClose(in: window, controller.requestWindowClose) else { return ["status": "asking"] }
        return ["status": WindowManager.shared.windows.contains(window) ? "cleared" : "closed"]
    }
}
