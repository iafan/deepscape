//
//  PageDialog.swift
//  Deepscape
//
//  One dialog a page opened with window.alert / confirm / prompt. The page stands still until it's
//  answered, by the user on its card (`PaneDialogs`) or by a program that controls the page
//  (`answer-dialog`), whichever comes first.
//

import Foundation

struct PageDialog {
    enum Kind: String { case alert, confirm, prompt }

    let id: UUID
    let kind: Kind
    let message: String
    /// A prompt's text to start from, which is its answer when accepted without another.
    let defaultText: String?
    /// Settles the dialog and takes its card away. `text` counts only for an accepted prompt.
    let answer: (_ accept: Bool, _ text: String?) -> Void
}
