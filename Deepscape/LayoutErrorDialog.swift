//
//  LayoutErrorDialog.swift
//  Deepscape
//
//  Tells the user what's wrong with a layout or config file they asked to open (or, for `ds close`,
//  to close).
//

import AppKit
import SwiftUI

enum LayoutErrorDialog {
    /// Shown on `window`, or on its own without one. `file` is nil for the clipboard.
    static func show(_ error: Error, file: String?, on window: NSWindow?) {
        let title = file.map { "There’s a problem with “\(($0 as NSString).lastPathComponent)”." }
            ?? "The clipboard doesn’t hold a valid layout."
        sessionLog("LayoutErrorDialog: \(file ?? "clipboard"): \(error.localizedDescription)")
        // Deferred so an open panel that's just closing has left the window.
        DispatchQueue.main.async {
            Task {
                await SheetPresenter.present(on: window) { (finish: @escaping () -> Void) -> MessageSheet in
                    MessageSheet(title: title, message: error.localizedDescription, detail: file, kind: .error,
                                 onConfirm: { _ in finish() })
                }
            }
        }
    }
}
