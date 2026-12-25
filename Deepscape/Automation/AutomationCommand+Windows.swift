//
//  AutomationCommand+Windows.swift
//  Deepscape
//
//  The automation commands that act on a window.
//

import Foundation

extension AutomationCommand {
    /// Closes `window` as its close button would, so it may ask the user first, or keep the
    /// window open on a New Tab. `status` says which: `closed`, `asking` or `cleared`.
    static func closeWindow(_ parameters: [String: Any]) throws -> [String: Any] {
        let (controller, window) = try findWindow(parameters)
        guard try requestClose(in: window, controller.requestWindowClose) else { return ["status": "asking"] }
        return ["status": WindowManager.shared.windows.contains(window) ? "cleared" : "closed"]
    }
}
