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

    /// Present `content` and await the single result it reports through the supplied `finish`
    /// callback. Attaches as a document-modal sheet when `parent` is non-nil; otherwise shows
    /// a centered standalone window (used by flows with no owning window, e.g. the updater,
    /// which the app-modal NSAlerts it replaces did not have one either). The first `finish`
    /// call wins; later ones are ignored.
    @MainActor
    static func present<Content: View, Result>(
        on parent: NSWindow?,
        @ViewBuilder _ content: @escaping (@escaping (Result) -> Void) -> Content
    ) async -> Result {
        await withCheckedContinuation { continuation in
            var sheet: NSWindow!
            var resumed = false
            let finish: (Result) -> Void = { value in
                guard !resumed else { return }
                resumed = true
                if let parent { parent.endSheet(sheet) } else { sheet.orderOut(nil) }
                continuation.resume(returning: value)
            }
            sheet = NSWindow(contentViewController: NSHostingController(rootView: content(finish)))
            if let parent {
                parent.beginSheet(sheet)
            } else {
                sheet.styleMask = [.titled]
                sheet.center()
                sheet.makeKeyAndOrderFront(nil)
            }
        }
    }

    /// Result-less variant of the async `present` for sheets that only need an acknowledgement
    /// (e.g. an OK button). Awaits until the content calls its `finish` closure.
    @MainActor
    static func present<Content: View>(
        on parent: NSWindow?,
        @ViewBuilder _ content: @escaping (@escaping () -> Void) -> Content
    ) async {
        let _: Bool = await present(on: parent) { finish in
            content { finish(true) }
        }
    }
}
