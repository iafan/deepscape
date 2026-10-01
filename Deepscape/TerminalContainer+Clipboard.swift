//
//  TerminalContainer+Clipboard.swift
//  Deepscape
//
//  Asking before libghostty completes a clipboard request it flagged: an unsafe paste, or a
//  program reading, writing or listing the clipboard.
//

import Cocoa
import GhosttyKit
import SwiftUI

extension TerminalContainer {
    /// Ask whether to allow `confirmation`, then complete or deny the request `state` names.
    /// libghostty holds the request open until one of the two is called, so every path ends in
    /// exactly one of them — except a surface freed while the prompt was up, whose request
    /// went with it.
    func confirmClipboardRequest(_ confirmation: TerminalClipboardConfirmation,
                                 state: UnsafeMutableRawPointer) {
        // No window means no place to ask, so the request is denied rather than allowed
        // unconfirmed (mirrors `openHyperlink`).
        guard let window else {
            if let surface { ghostty_surface_deny_clipboard_request(surface, state) }
            return
        }
        SheetPresenter.present(on: window) { [weak self] dismiss in
            MessageSheet(
                title: confirmation.title,
                message: confirmation.message,
                detail: confirmation.detail,
                kind: .warning,
                confirmTitle: confirmation.confirmTitle,
                cancelTitle: confirmation.cancelTitle,
                onConfirm: { _ in
                    dismiss()
                    guard let surface = self?.surface else { return }
                    confirmation.complete(surface: surface, state: state)
                },
                onCancel: {
                    dismiss()
                    guard let surface = self?.surface else { return }
                    ghostty_surface_deny_clipboard_request(surface, state)
                }
            )
        }
    }
}
