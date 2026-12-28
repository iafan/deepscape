//
//  AutomationCommand+History.swift
//  Deepscape
//
//  Layout undo and redo for scripts/test-layouts.mjs. Debug builds only: the history spans the whole
//  app, so in a shipped one a program could undo something the user just did.
//

#if DEBUG
import Foundation

extension AutomationCommand {
    static func undoLayout() throws -> [String: Any] {
        guard AppLayoutHistory.shared.canUndo else {
            throw AutomationError(code: "not-allowed", message: "there’s nothing to undo")
        }
        AppLayoutHistory.shared.undo()
        return [:]
    }

    static func redoLayout() throws -> [String: Any] {
        guard AppLayoutHistory.shared.canRedo else {
            throw AutomationError(code: "not-allowed", message: "there’s nothing to redo")
        }
        AppLayoutHistory.shared.redo()
        return [:]
    }
}
#endif
