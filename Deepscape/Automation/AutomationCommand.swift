//
//  AutomationCommand.swift
//  Deepscape
//
//  What an allowed program can ask for over the automation socket. Each command runs the code
//  its counterpart in the UI does, and lives in the `AutomationCommand+<Subject>` extension for what
//  it acts on; `tree`, which only reads, is `AutomationTree`. Ids are the live objects' own: a
//  window's is its config `id`, while tabs' and groups' last until Deepscape quits.
//
//  The user's private browsing is out of reach (see `AutomationSession`): a privacy window is left
//  out, and a privacy tab in a regular window appears only as `{"private": true}`, which keeps the
//  positions of the tabs around it.
//

import Foundation

struct AutomationError: Error {
    let code: String
    let message: String

    static func notFound(_ kind: String, _ id: String?) -> AutomationError {
        AutomationError(code: "not-found", message: id.map { "no \(kind) with id \($0)" } ?? "“\(kind)” is missing")
    }
}

enum AutomationCommand: String {
    case tree
    case openLayout = "open-layout"
    case saveLayout = "save-layout"
    case selectTab = "select-tab"
    case moveTab = "move-tab"
    case editTab = "edit-tab"
    case closeTab = "close-tab"
    case closeWindow = "close-window"

    func run(_ parameters: [String: Any], in session: AutomationSession) throws -> [String: Any] {
        switch self {
        case .tree: return AutomationTree.describe(session)
        case .openLayout: return try Self.openLayout(parameters, session)
        case .saveLayout: return try Self.saveLayout(parameters, session)
        case .selectTab: return try Self.selectTab(parameters, session)
        case .moveTab: return try Self.moveTab(parameters, session)
        case .editTab: return try Self.editTab(parameters, session)
        case .closeTab: return try Self.closeTab(parameters, session)
        case .closeWindow: return try Self.closeWindow(parameters, session)
        }
    }
}
