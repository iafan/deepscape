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
    /// call wins; later ones are ignored. `onOpen` receives the dialog's window, for a caller
    /// that needs to bring it forward again while it waits for the answer.
    @MainActor
    static func present<Content: View, Result>(
        on parent: NSWindow?,
        onOpen: ((NSWindow) -> Void)? = nil,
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
            let hosting = NSHostingController(rootView: content(finish))
            if let parent {
                sheet = NSWindow(contentViewController: hosting)
                parent.beginSheet(sheet)
            } else {
                // Detached: the window uses `.fullSizeContentView` under a transparent title bar,
                // which otherwise makes the hosting view reserve a safe-area inset the height of the
                // (invisible) title bar. That inset both pushes the content down and inflates the
                // view's fittingSize, so the window can't size tight to the content (a fixed gap
                // above, or below once the content ignores it). Drop the safe area entirely so the
                // content fills the window and `fittingSize` is exact.
                (hosting.view as? NSHostingView<Content>)?.safeAreaRegions = []
                sheet = NSWindow(contentViewController: hosting)
                presentStandalone(sheet)
            }
            onOpen?(sheet)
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

    /// Show `window` as a self-contained, centered dialog for flows with no owning window (e.g.
    /// the software updater). The MessageSheet content fills the window under a transparent,
    /// title-less title bar, so it reads as the same floating panel a document-modal sheet would —
    /// just standing on its own rather than latched onto whatever window happens to be frontmost.
    private static func presentStandalone(_ window: NSWindow) {
        window.styleMask = [.titled, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        // A document-modal sheet inherits its light/dark appearance from the parent window; a
        // detached dialog has no window to inherit from, so force it from the global config style
        // (the same source every Deepscape window uses). This drives the hosted SwiftUI content's
        // colorScheme too, so MessageSheet renders for the right theme.
        window.appearance = AppSettings.shared.globalTheme.appearance
        // Size the window to its content before centering — otherwise `center()` positions the
        // window's initial (pre-layout) frame and it lands off-center once the content lays out.
        // `center()` already biases slightly above the vertical center, matching the About dialog.
        if let content = window.contentView {
            window.setContentSize(content.fittingSize)
        }
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
}
