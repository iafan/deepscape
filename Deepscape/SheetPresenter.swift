//
//  SheetPresenter.swift
//  Deepscape
//
//  Presents a SwiftUI view as a document-modal sheet on a parent window, hosting it in an
//  NSHostingController. The content builder receives a `dismiss` closure that ends the
//  sheet, so the view's buttons can close it. Shared by the app's SwiftUI sheets
//  (ExternalLinkSheet, TabEditSheet, …) so each one doesn't repeat the AppKit plumbing.
//

import AppKit
import SwiftUI

enum SheetPresenter {
    static func present<Content: View>(
        on parent: NSWindow,
        @ViewBuilder _ content: (@escaping () -> Void) -> Content
    ) {
        var sheet: NSWindow!
        let dismiss: () -> Void = { [weak parent] in
            if let parent, let sheet { parent.endSheet(sheet) }
        }
        sheet = NSWindow(contentViewController: NSHostingController(rootView: content(dismiss)))
        parent.beginSheet(sheet)
    }
}
