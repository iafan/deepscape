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

    /// Open every window of the configs `url` names (see `WindowManager.open`, which brings
    /// them to the front and makes the `focused` one key).
    func handleOpen(_ url: URL) {
        sessionLog("ConfigFileHandler: handleOpen received \(url.absoluteString)")
        guard let target = URLResolver.shared.resolve(url) else { return }
        let windows = loadWindows(target.configPaths)
        sessionLog("ConfigFileHandler: loaded \(windows.count) window(s) from \(target.configPaths.count) config(s)")

        if windows.isEmpty {
            if let existing = WindowController.frontmost {
                sessionLog("ConfigFileHandler: no windows loaded, activating an existing window")
                existing.window?.makeKeyAndOrderFront(nil)
            } else {
                sessionLog("ConfigFileHandler: no windows loaded, no existing windows, creating blank window")
                WindowManager.shared.createNewWindow()
            }
        } else {
            WindowManager.shared.open(windows)
        }

        NSApp.activate(ignoringOtherApps: true)
    }

    /// Close the open windows whose ids appear in the configs `url` names.
    func handleClose(_ url: URL) {
        sessionLog("ConfigFileHandler: handleClose received \(url.absoluteString)")
        guard let target = URLResolver.shared.resolve(url) else { return }
        WindowManager.shared.close(loadWindows(target.configPaths))
    }

    /// The windows of the configs at `paths`. A bad config is reported and the others still load.
    private func loadWindows(_ paths: [String]) -> [WindowConfig] {
        paths.flatMap { path -> [WindowConfig] in
            do {
                return try Workspace.loadConfigFile(at: path)
            } catch {
                LayoutErrorDialog.show(error, file: path, on: nil)
                return []
            }
        }
    }
}
