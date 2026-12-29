//
//  LayoutErrorDialog.swift
//  Deepscape
//
//  Tells the user what's wrong with a layout or config file they asked to open (or, for `ds close`,
//  to close), or that a paste into a blank tab found nothing to open.
//

import AppKit
import SwiftUI

enum LayoutErrorDialog {
    /// Shown on `window`, or on its own without one. `file` is nil for the clipboard.
    static func show(_ error: Error, file: String?, on window: NSWindow?) {
        let title = file.map { "There’s a problem with “\(($0 as NSString).lastPathComponent)”." }
            ?? "The clipboard doesn’t hold a valid layout."
        present(title: title, message: error.localizedDescription, detail: file, on: window)
    }

    /// The clipboard holds nothing a blank tab can open (see `WindowController.chooseNewTab`).
    static func showNothingToPaste(on window: NSWindow?) {
        present(title: "There’s nothing to open on the clipboard.",
                message: "Copy a web address, a file or its path, a few words to search for, "
                    + "or a layout, and paste again.",
                detail: nil, on: window)
    }

    private static func present(title: String, message: String, detail: String?, on window: NSWindow?) {
        sessionLog("LayoutErrorDialog: \(detail ?? "clipboard"): \(message)")
        // Deferred so an open panel that's just closing has left the window.
        DispatchQueue.main.async {
            Task {
                await SheetPresenter.present(on: window) { (finish: @escaping () -> Void) -> MessageSheet in
                    MessageSheet(title: title, message: message, detail: detail, kind: .error,
                                 onConfirm: { _ in finish() })
                }
            }
        }
    }
}
