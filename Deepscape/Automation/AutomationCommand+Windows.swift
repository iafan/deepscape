//
//  AutomationCommand+Windows.swift
//  Deepscape
//
//  The automation commands that act on a window.
//

import AppKit

extension AutomationCommand {
    /// Closes `window` as its close button would, so it may ask the user first, or keep the
    /// window open on a New Tab. `status` says which: `closed`, `asking` or `cleared`.
    static func closeWindow(_ parameters: [String: Any], _ session: AutomationSession) throws -> [String: Any] {
        let (controller, window) = try session.findWindow(parameters)
        guard try requestClose(in: window, controller.requestWindowClose) else { return ["status": "asking"] }
        return ["status": WindowManager.shared.windows.contains(window) ? "cleared" : "closed"]
    }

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
