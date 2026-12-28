//
//  AutomationCommand.swift
//  Deepscape
//
//  What an allowed program can ask for over the automation socket. Each command runs the code
//  its counterpart in the UI does, and lives in the `AutomationCommand+<Subject>` extension for what
//  it acts on; `tree`, which only reads, is `AutomationTree`. Ids are the live objects' own: a
//  window's is its config `id`, while tabs', groups' and splits' last until Deepscape quits.
//
//  The user's private browsing is out of reach (see `AutomationSession`): a privacy window is left
//  out, and a privacy tab in a regular window appears only as `{"private": true}`, which keeps the
//  positions of the tabs around it. Pages are guarded further: a program controls one in a regular
//  tab only once the user allows that tab.
//

import Foundation

struct AutomationError: Error {
    let code: String
    let message: String
    /// More fields for the error in the reply.
    var details: [String: Any] = [:]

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
    case split
    case addPane = "add-pane"
    case swapPanes = "swap-panes"
    case resizePanes = "resize-panes"
    case wrap, unwrap
    case navigate
    case waitFor = "wait-for"
    case readPage = "read-page"
    case readConsole = "read-console"
    case runScript = "run-script"
    case screenshot
    case click, type
    case pressKey = "press-key"
    case selectOption = "select-option"
    case answerDialog = "answer-dialog"
    #if DEBUG
    case undoLayout = "undo"
    case redoLayout = "redo"
    #endif

    /// What a command comes to: a result right away, or work that waits — for the user or a page.
    enum Work {
        case finished([String: Any])
        case running(() async throws -> [String: Any])
    }

    func start(_ parameters: [String: Any], in session: AutomationSession) throws -> Work {
        switch self {
        case .tree: return .finished(AutomationTree.describe(session))
        case .openLayout: return .finished(try Self.openLayout(parameters, session))
        case .saveLayout: return .finished(try Self.saveLayout(parameters, session))
        case .selectTab: return .finished(try Self.selectTab(parameters, session))
        case .moveTab: return .finished(try Self.moveTab(parameters, session))
        case .editTab: return .finished(try Self.editTab(parameters, session))
        case .closeTab: return .finished(try Self.closeTab(parameters, session))
        case .closeWindow: return .finished(try Self.closeWindow(parameters, session))
        case .split: return .finished(try Self.split(parameters, session))
        case .addPane: return .finished(try Self.addPane(parameters, session))
        case .swapPanes: return .finished(try Self.swapPanes(parameters, session))
        case .resizePanes: return .finished(try Self.resizePanes(parameters, session))
        case .wrap: return .finished(try Self.wrap(parameters, session))
        case .unwrap: return .finished(try Self.unwrap(parameters, session))
        case .navigate: return try Self.navigate(parameters, session)
        case .waitFor: return try Self.waitFor(parameters, session)
        case .readPage: return try Self.readPage(parameters, session)
        case .readConsole: return try Self.readConsole(parameters, session)
        case .runScript: return try Self.runScript(parameters, session)
        case .screenshot: return try Self.screenshot(parameters, session)
        case .click: return try Self.click(parameters, session)
        case .type: return try Self.type(parameters, session)
        case .pressKey: return try Self.pressKey(parameters, session)
        case .selectOption: return try Self.selectOption(parameters, session)
        case .answerDialog: return try Self.answerDialog(parameters, session)
        #if DEBUG
        case .undoLayout: return .finished(try Self.undoLayout())
        case .redoLayout: return .finished(try Self.redoLayout())
        #endif
        }
    }
}
