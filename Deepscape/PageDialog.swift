//
//  PageDialog.swift
//  Deepscape
//
//  Something a page asked with window.alert / confirm / prompt or a file picker. The user answers on
//  its card (`PaneDialogs`), or a program that controls the page does (`answer-dialog`), whichever
//  comes first. A file picker is here only when a program's action opened it: it has no card, and is
//  the program's alone to answer.
//

import Foundation

struct PageDialog {
    enum Kind: String { case alert, confirm, prompt, file }

    enum Answer {
        case cancel
        /// `text` counts only for a prompt, `files` only for a file picker.
        case accept(text: String? = nil, files: [URL] = [])
    }

    let id: UUID
    let kind: Kind
    var message = ""
    /// A prompt's text to start from, which is its answer when accepted without another.
    var defaultText: String?
    var allowsMultiple = false
    var allowsFolders = false
    /// Settles the dialog and takes its card away.
    let answer: (Answer) -> Void

    /// Whether the page stands still until it's answered.
    var blocksPage: Bool { kind != .file }
}
