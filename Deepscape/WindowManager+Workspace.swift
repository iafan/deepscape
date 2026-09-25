//
//  WindowManager+Workspace.swift
//  Deepscape
//
//  Bringing a workspace's windows into the open set — the one path shared by session
//  restore, `ds open` and Import Session.
//

import AppKit

extension WindowManager {
    /// Open `windows` back-to-front: a window whose id matches an open window updates that
    /// window in place (content and placements); any other opens as a new window. Open windows
    /// not listed are left alone. Returns the windows' controllers, in list order.
    @discardableResult
    func open(_ windows: [WindowConfig]) -> [WindowController] {
        windows.compactMap { config in
            if let id = config.id, let controller = WindowController.allControllers.first(where: {
                $0.window != nil && $0.windowID == id
            }) {
                sessionLog("WindowManager: updating open window \(id)")
                controller.apply(config)
                controller.placeWindow(fallback: controller.window?.screen)
                return controller
            }
            let window = createWindow(config: config)
            return WindowController.allControllers.first { $0.window === window }
        }
    }

    /// Close the open windows whose ids appear in `windows`.
    func close(_ windows: [WindowConfig]) {
        let ids = Set(windows.compactMap(\.id))
        for controller in WindowController.allControllers where ids.contains(controller.windowID) {
            sessionLog("WindowManager: closing window \(controller.windowID)")
            controller.window?.close()
        }
    }
}
