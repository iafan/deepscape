//
//  AutomationTabApproval.swift
//  Deepscape
//
//  Asks the user whether an allowed program may control the page in one of their tabs, in a dialog
//  over that tab. The tab is highlighted and a notification leads to it; it's never selected for the
//  user. What an answer covers is up to the `AutomationSession` that asks.
//

import AppKit

final class AutomationTabApproval {
    static let shared = AutomationTabApproval()

    enum Answer {
        case allowed, denied
        /// The program disconnected or the tab closed before the user answered.
        case withdrawn
    }

    private struct Question {
        let id: UUID
        let surfaceID: UUID
        let caller: AutomationCaller
        let answer: (Answer) -> Void
        /// Where it shows; nil while the tab has no view.
        weak var dialogs: PaneDialogs?

        /// Names the notification, so it can be taken back.
        var tag: String { "control:\(id.uuidString)" }
    }

    /// How long after appearing the question ignores clicks aimed at what it covered.
    private static let strayClickTime: TimeInterval = 0.5

    private var questions: [Question] = []

    private init() {
        SurfaceRegistry.shared.observeWindowReferences { [weak self] open in
            guard let self else { return }
            for question in questions where !open.contains(question.surfaceID) { settle(question.id, .withdrawn) }
        }
    }

    /// Asks about the tab holding `surfaceID`. Cancelling the task withdraws the question.
    func ask(about surfaceID: UUID, for caller: AutomationCaller) async -> Answer {
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else { return continuation.resume(returning: .withdrawn) }
                show(Question(id: id, surfaceID: surfaceID, caller: caller) { continuation.resume(returning: $0) })
            }
        } onCancel: {
            Task { @MainActor in self.settle(id, .withdrawn) }
        }
    }

    /// Shows the questions about `surfaceID` over its view, which a tab gets only when it's first
    /// shown.
    func attach(to host: WebHostView, surfaceID: UUID) {
        for index in questions.indices where questions[index].surfaceID == surfaceID {
            questions[index].dialogs = host.dialogs
            host.dialogs.show(.init(id: questions[index].id, sheet: sheet(for: questions[index], in: host.dialogs)))
        }
    }

    private func show(_ question: Question) {
        sessionLog("AutomationTabApproval: \(question.caller.path) asks for tab \(question.surfaceID.uuidString.prefix(4))")
        var question = question
        let host = SurfaceRegistry.shared.view(for: question.surfaceID) as? WebHostView
        question.dialogs = host?.dialogs
        questions.append(question)
        if let host { host.dialogs.show(.init(id: question.id, sheet: sheet(for: question, in: host.dialogs))) }

        let title = SurfaceRegistry.shared.hostController(forSurface: question.surfaceID)?
            .allTabs.first { $0.surfaceID == question.surfaceID }?.displayTitle ?? "a tab"
        SurfaceRegistry.shared.deliverNotification(
            surfaceID: question.surfaceID, title: "Allow “\(question.caller.name)” to control a tab?",
            body: title, transient: true, options: TabNotificationOptions(tag: question.tag))
    }

    private func sheet(for question: Question, in dialogs: PaneDialogs) -> MessageSheet {
        let id = question.id, surfaceID = question.surfaceID
        let answer: (Answer) -> Void = { [weak self, weak dialogs] answer in
            guard let self, let dialogs, dialogs.timeOnScreen > Self.strayClickTime else { return }
            settle(id, answer)
            SurfaceRegistry.shared.focusDialogOwner(surfaceID: surfaceID)
        }
        return MessageSheet(
            title: "Allow “\(question.caller.name)” to control this tab?",
            message: "Until it disconnects, it can read and change this page, and open any other site in this "
                + "tab, signed in as you.",
            detail: question.caller.path,
            kind: .warning, confirmTitle: "Allow", cancelTitle: "Don’t Allow", returnConfirms: false,
            onConfirm: { _ in answer(.allowed) }, onCancel: { answer(.denied) })
    }

    private func settle(_ id: UUID, _ answer: Answer) {
        guard let index = questions.firstIndex(where: { $0.id == id }) else { return }
        let question = questions.remove(at: index)
        sessionLog("AutomationTabApproval: \(question.caller.path) — \(answer)")
        question.dialogs?.remove(id)
        EventBus.shared.clear(tag: question.tag)
        SystemNotificationForwarder.shared.withdraw(surfaceID: question.surfaceID, tag: question.tag)
        question.answer(answer)
    }
}
