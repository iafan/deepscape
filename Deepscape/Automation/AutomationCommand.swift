//
//  AutomationCommand.swift
//  Deepscape
//
//  What an allowed program can ask for over the automation socket. Each command runs the code
//  its counterpart in the UI does, and lives in the `AutomationCommand+<Subject>` extension for what
//  it acts on; `tree`, which only reads, is `AutomationTree`. Ids are the live objects' own: a
//  window's is its config `id`, while tabs' and groups' last until Deepscape quits.
//
//  Private browsing is out of reach: a privacy window is left out, and a privacy tab in a regular
//  window appears only as `{"private": true}`, which keeps the positions of the tabs around it.
//

import Foundation

struct AutomationError: Error {
    let code: String
    let message: String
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

    func run(_ parameters: [String: Any]) throws -> [String: Any] {
        switch self {
        case .tree: return AutomationTree.describe()
        case .openLayout: return try Self.openLayout(parameters)
        case .saveLayout: return try Self.saveLayout(parameters)
        case .selectTab: return try Self.selectTab(parameters)
        case .moveTab: return try Self.moveTab(parameters)
        case .editTab: return try Self.editTab(parameters)
        case .closeTab: return try Self.closeTab(parameters)
        case .closeWindow: return try Self.closeWindow(parameters)
        }
    }
}
