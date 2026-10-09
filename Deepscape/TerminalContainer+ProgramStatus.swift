//
//  TerminalContainer+ProgramStatus.swift
//  Deepscape
//
//  Notifying when a program in a terminal reports that it's blocked on the user, done or
//  failed, through the program status protocol (OSC 7501). The overlay
//  (ghostty-ext/src/program_status.zig) hands over every report unfiltered; Deepscape keeps no
//  records, notifies only on the states worth interrupting for, and posts every report to the
//  `EventBus` (`onProgramStatus`) for plugin apps that subscribe.
//

import Foundation
import GhosttyKit

/// A program status report, copied off libghostty's IO thread.
struct ProgramStatusReport {
    let state: ghostty_deepscape_program_status_state_e
    let kind: ghostty_deepscape_program_status_kind_e
    let progress: Int8
    let id: String
    let app: String
    let title: String
    let message: String

    init(_ report: ghostty_deepscape_program_status_s) {
        state = ghostty_deepscape_program_status_state_e(rawValue: report.state)
        kind = ghostty_deepscape_program_status_kind_e(rawValue: report.kind)
        progress = report.progress
        id = Self.string(report.id, report.id_len)
        app = Self.string(report.app, report.app_len)
        title = Self.displayText(Self.string(report.title, report.title_len))
        message = Self.displayText(Self.string(report.message, report.message_len))
    }

    /// Route every surface's reports to its container: each one to `onProgramStatus`, and those
    /// worth a notification through `notifyProgramStatus`. Call once, after `ghostty_init`;
    /// setting the callback is also what makes libghostty answer a program's support query, so
    /// programs only report once this is in place.
    static func install() {
        ghostty_deepscape_set_program_status_cb { surface, report in
            guard let surface, let report,
                  let userdata = ghostty_surface_userdata(surface) else { return }
            // Runs on the surface's IO thread with the terminal locked, and the strings live
            // only for this call: copy them here and act on the main thread. The container
            // is resolved now, while the surface — and so its owner — is alive (mirrors the
            // action callback in `TerminalApp`).
            let container = Unmanaged<TerminalContainer>.fromOpaque(userdata).takeUnretainedValue()
            let copy = ProgramStatusReport(report.pointee)
            DispatchQueue.main.async {
                container.onProgramStatus?(copy)
                container.notifyProgramStatus(copy)
            }
        }
    }

    /// The report as an `EventBus` payload: the state and kind by their protocol names, and
    /// only the values the program sent.
    var eventPayload: [String: String] {
        var payload = ["state": Self.stateNames[Int(state.rawValue)] ?? "unknown"]
        let values = [
            "kind": Self.kindNames[Int(kind.rawValue)] ?? "",
            "progress": progress >= 0 ? String(progress) : "",
            "id": id, "app": app, "title": title, "message": message,
        ]
        for (key, value) in values where !value.isEmpty {
            payload[key] = value
        }
        return payload
    }

    private static let stateNames: [Int: String] = [
        Int(GHOSTTY_DEEPSCAPE_PROGRAM_STATUS_IDLE.rawValue): "idle",
        Int(GHOSTTY_DEEPSCAPE_PROGRAM_STATUS_WORKING.rawValue): "working",
        Int(GHOSTTY_DEEPSCAPE_PROGRAM_STATUS_DONE.rawValue): "done",
        Int(GHOSTTY_DEEPSCAPE_PROGRAM_STATUS_BLOCKED.rawValue): "blocked",
        Int(GHOSTTY_DEEPSCAPE_PROGRAM_STATUS_ERROR.rawValue): "error",
        Int(GHOSTTY_DEEPSCAPE_PROGRAM_STATUS_CLEAR.rawValue): "clear",
    ]

    private static let kindNames: [Int: String] = [
        Int(GHOSTTY_DEEPSCAPE_PROGRAM_STATUS_KIND_PERMISSION.rawValue): "permission",
        Int(GHOSTTY_DEEPSCAPE_PROGRAM_STATUS_KIND_QUESTION.rawValue): "question",
        Int(GHOSTTY_DEEPSCAPE_PROGRAM_STATUS_KIND_AUTH.rawValue): "auth",
    ]

    private static func string(_ ptr: UnsafePointer<CChar>?, _ len: UInt) -> String {
        guard let ptr, len > 0 else { return "" }
        return String(decoding: UnsafeRawBufferPointer(start: ptr, count: Int(len)), as: UTF8.self)
    }

    /// Program text with its bidirectional controls removed. libghostty already drops control
    /// characters, but an override shown outside the terminal could reorder the banner's text
    /// into something the program didn't visibly send.
    private static func displayText(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.filter { scalar in
            !(0x202A...0x202E).contains(scalar.value)
                && !(0x2066...0x2069).contains(scalar.value)
                && ![0x200E, 0x200F, 0x061C].contains(scalar.value)
        }))
    }
}

extension TerminalContainer {
    /// Notify when a program is blocked on the user, done or failed; other states (idle,
    /// working, clear) only describe progress. Delivery goes through `onNotification` like any
    /// terminal notification, so a report from the tab in view follows the Notifications
    /// settings' active-tab rule.
    func notifyProgramStatus(_ report: ProgramStatusReport) {
        let outcome: String
        switch report.state {
        case GHOSTTY_DEEPSCAPE_PROGRAM_STATUS_BLOCKED:
            switch report.kind {
            case GHOSTTY_DEEPSCAPE_PROGRAM_STATUS_KIND_PERMISSION: outcome = "needs permission"
            case GHOSTTY_DEEPSCAPE_PROGRAM_STATUS_KIND_QUESTION: outcome = "has a question"
            case GHOSTTY_DEEPSCAPE_PROGRAM_STATUS_KIND_AUTH: outcome = "needs you to sign in"
            default: outcome = "needs your input"
            }
        case GHOSTTY_DEEPSCAPE_PROGRAM_STATUS_DONE: outcome = "finished"
        case GHOSTTY_DEEPSCAPE_PROGRAM_STATUS_ERROR: outcome = "failed"
        default: return
        }

        // The program's own title wins; otherwise the state says what happened, naming the
        // program when it gave a name.
        let title = report.title.isEmpty
            ? "\(report.app.isEmpty ? "Program" : report.app) \(outcome)"
            : report.title
        // Without a message, the directory is what tells terminals apart (as for a finished
        // command, `notifyCommandFinished`).
        var body = report.message
        if body.isEmpty, let pwd = notificationPwd {
            body = "In \(pwd)."
        }
        onNotification?(title, body)
    }
}
