//
//  WindowManager+Workspace.swift
//  Deepscape
//
//  Bringing a workspace's windows into the open set — the one path shared by session
//  restore, `ds open` and importing a session.
//

import AppKit

extension WindowManager {
    /// Open `windows` back-to-front: a window whose id matches an open window updates that
    /// window in place (content and placements); any other opens as a new window. Open windows
    /// not listed are left alone. Returns the windows' controllers, in list order.
    ///
    /// The listed windows are then brought to the front in list order and one becomes key: the
    /// window marked `focused`, else the last that isn't `alwaysOnTop`. List order alone can't
    /// say which — a floating window always ranks frontmost when the session is saved, so the
    /// last window is often a floating one the user wasn't working in.
    @discardableResult
    func open(_ windows: [WindowConfig]) -> [WindowController] {
        let opened: [(config: WindowConfig, controller: WindowController)] = windows.compactMap { config in
            if let id = config.id, let controller = WindowController.allControllers.first(where: {
                $0.window != nil && $0.windowID == id
            }) {
                sessionLog("WindowManager: updating open window \(id)")
                controller.apply(config)
                controller.placeWindow(fallback: controller.window?.screen)
                return (config, controller)
            }
            let window = createWindow(config: config)
            return WindowController.allControllers.first { $0.window === window }.map { (config, $0) }
        }

        let key = opened.last { $0.config.focused == true }
            ?? opened.last { $0.config.alwaysOnTop != true }
        // After the windows' deferred placement (`createWindow` queues it first), so moving a
        // window to its desktop can't take key status from the one chosen here.
        DispatchQueue.main.async {
            for entry in opened where entry.controller !== key?.controller {
                entry.controller.window?.orderFront(nil)
            }
            key?.controller.window?.makeKeyAndOrderFront(nil)
        }
        return opened.map(\.controller)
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
