//
//  ConfigFileHandler.swift
//  Deepscape
//
//  Handles the `deepscape://open` and `deepscape://close` URLs behind `ds open` / `ds close`:
//  loads the named config files and opens or closes their windows. Nothing is watched — a
//  config applies when it's opened, so an edited config takes effect on the next `ds open`.
//

import AppKit

class ConfigFileHandler {
    static let shared = ConfigFileHandler()

    /// Open every window of the configs `url` names (see `WindowManager.open`), then bring
    /// them to the front — any marked `focused` last, so it ends up key.
    func handleOpen(_ url: URL) {
        sessionLog("ConfigFileHandler: handleOpen received \(url.absoluteString)")
        guard let target = URLResolver.shared.resolve(url) else { return }
        let windows = target.configPaths.flatMap { Workspace.loadConfigFile(at: $0) ?? [] }
        sessionLog("ConfigFileHandler: loaded \(windows.count) window(s) from \(target.configPaths.count) config(s)")

        if windows.isEmpty {
            if let existing = WindowController.allControllers.first(where: { $0.window != nil }) {
                sessionLog("ConfigFileHandler: no windows loaded, activating an existing window")
                existing.window?.makeKeyAndOrderFront(nil)
            } else {
                sessionLog("ConfigFileHandler: no windows loaded, no existing windows, creating blank window")
                WindowManager.shared.createWindow()
            }
        } else {
            let controllers = WindowManager.shared.open(windows)
            let focused = zip(windows, controllers).filter { $0.0.focused == true }.map(\.1)
            let unfocused = controllers.filter { c in !focused.contains { $0 === c } }
            for controller in unfocused { controller.window?.orderFront(nil) }
            for controller in focused { controller.window?.makeKeyAndOrderFront(nil) }
        }

        NSApp.activate(ignoringOtherApps: true)
    }

    /// Close the open windows whose ids appear in the configs `url` names.
    func handleClose(_ url: URL) {
        sessionLog("ConfigFileHandler: handleClose received \(url.absoluteString)")
        guard let target = URLResolver.shared.resolve(url) else { return }
        WindowManager.shared.close(target.configPaths.flatMap { Workspace.loadConfigFile(at: $0) ?? [] })
    }
}
