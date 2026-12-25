//
//  AutomationApproval.swift
//  Deepscape
//
//  Asks the user whether a program that connected to the automation socket may control Deepscape.
//  One question shows at a time. An answer covers the one connection it was asked for and isn't
//  saved; a refusal also blocks the program, so it can't reconnect and ask in a loop, until
//  Deepscape quits or automation is turned off.
//

import AppKit
import SwiftUI

final class AutomationApproval {
    static let shared = AutomationApproval()

    enum Answer {
        case allowed, denied
        /// There's no window to ask on.
        case noWindow
        /// The window asking was closed, which isn't an answer.
        case interrupted
    }

    private struct Question {
        let id: UUID
        let caller: AutomationCaller
        let completion: (Answer) -> Void
    }

    private var waiting: [Question] = []
    private var current: Question?
    private var dismissCurrent: (() -> Void)?
    private var windowCloseObserver: NSObjectProtocol?
    private var blocked: Set<String> = []

    private init() {}

    /// Asks about `caller`, once any earlier questions are answered. Returns an id to `cancel`
    /// with. `completion` never runs before this returns.
    func ask(about caller: AutomationCaller, completion: @escaping (Answer) -> Void) -> UUID {
        let question = Question(id: UUID(), caller: caller, completion: completion)
        waiting.append(question)
        DispatchQueue.main.async { [weak self] in self?.showNext() }
        return question.id
    }

    /// Withdraws a question whose connection is gone, without running its completion.
    func cancel(_ id: UUID) {
        waiting.removeAll { $0.id == id }
        guard current?.id == id else { return }
        endCurrent()
        showNext()
    }

    /// Forgets refusals, so turning automation off and on is a way to undo one.
    func unblockAll() { blocked = [] }

    private func showNext() {
        guard current == nil, !waiting.isEmpty else { return }
        let question = waiting.removeFirst()
        let caller = question.caller
        guard !blocked.contains(caller.blockKey) else {
            question.completion(.denied)
            return showNext()
        }
        guard let window = window(for: caller) else {
            question.completion(.noWindow)
            return showNext()
        }
        current = question
        windowCloseObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: window, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.answer(question, .interrupted) }
        }
        sessionLog("AutomationApproval: asking about \(caller.path)")
        SheetPresenter.present(on: window) { dismiss in
            sheet(for: question, dismiss: dismiss)
        }
        // The prompt never activates the app: a program could otherwise take the user's focus.
        if !NSApp.isActive { NSApp.requestUserAttention(.informationalRequest) }
    }

    private func sheet(for question: Question, dismiss: @escaping () -> Void) -> MessageSheet {
        dismissCurrent = dismiss
        let caller = question.caller
        let place = caller.location.map { "It’s running in “\($0)”. " } ?? ""
        return MessageSheet(
            title: "Allow “\(caller.name)” to control Deepscape?",
            message: place + "Until it disconnects, it can see your windows and the titles, addresses and settings "
                + "of your tabs, open, edit, move and close tabs, save layouts to files, "
                + "and run commands in terminals. It can open private windows of its own, "
                + "but yours stay hidden from it.",
            detail: caller.interpreter.map { "\(caller.path)\nrun by \($0)" } ?? caller.path,
            kind: .warning, confirmTitle: "Allow", cancelTitle: "Don’t Allow", returnConfirms: false,
            onConfirm: { [weak self] _ in self?.answer(question, .allowed) },
            onCancel: { [weak self] in self?.answer(question, .denied) }
        )
    }

    private func answer(_ question: Question, _ answer: Answer) {
        guard current?.id == question.id else { return }
        if answer == .denied { blocked.insert(question.caller.blockKey) }
        sessionLog("AutomationApproval: \(question.caller.path) — \(answer)")
        endCurrent()
        question.completion(answer)
        showNext()
    }

    private func endCurrent() {
        current = nil
        if let windowCloseObserver { NotificationCenter.default.removeObserver(windowCloseObserver) }
        windowCloseObserver = nil
        dismissCurrent?()
        dismissCurrent = nil
    }

    /// The window the caller's tab is in, else the frontmost one.
    private func window(for caller: AutomationCaller) -> NSWindow? {
        let own = caller.surfaceID.flatMap { id in
            WindowController.allControllers.first { $0.rootPane.allSurfaceIDs.contains(id) }?.window
        }
        if let own, own.isVisible, !own.isMiniaturized { return own }
        return (WindowController.frontmost ?? WindowController.frontToBack.first)?.window
    }
}
