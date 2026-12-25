//
//  SheetPresenter.swift
//  Deepscape
//
//  Presents a SwiftUI view as a document-modal sheet on a parent window, hosting it in an
//  NSHostingController. The content builder receives a `dismiss` closure that ends the
//  sheet, so the view's buttons can close it. Shared by the app's SwiftUI sheets
//  (ExternalLinkSheet, TabEditSheet, …) so each one doesn't repeat the AppKit plumbing.
//
//  A question that belongs to no window is shown as a standalone dialog that looks the same: in
//  front of the app's windows, or floating over every app (`presentFloating`).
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
            if let parent {
                sheet = NSWindow(contentViewController: NSHostingController(rootView: content(finish)))
                parent.beginSheet(sheet)
            } else {
                sheet = NSWindow(contentRect: .zero, styleMask: [.titled, .fullSizeContentView],
                                 backing: .buffered, defer: false)
                sheet.isReleasedWhenClosed = false
                fillStandalone(sheet, with: NSHostingView(rootView: content(finish)))
                NSApp.activate(ignoringOtherApps: true)
                sheet.makeKeyAndOrderFront(nil)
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

    /// Show `content` as a standalone dialog (see `fillStandalone`), floating above every app on every
    /// Space, for a question that comes up while the user may be working elsewhere. It neither
    /// activates Deepscape nor takes the keyboard, so typing can't answer it.
    @MainActor
    static func presentFloating<Content: View>(@ViewBuilder _ content: (@escaping () -> Void) -> Content) {
        let panel = NSPanel(contentRect: .zero, styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        let hosting = FloatingDialogView(rootView: content {
            panel.orderOut(nil)
            // The content holds the panel through this closure; dropping it frees both, once the
            // button that called this is done.
            DispatchQueue.main.async { panel.contentView = nil }
        })
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.canHide = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        // `center()` keeps to the window's screen: the one the user is working on.
        if let screen = NSScreen.main { panel.setFrameOrigin(screen.visibleFrame.origin) }
        fillStandalone(panel, with: hosting)
        panel.orderFrontRegardless()
    }

    /// Make `window` a self-contained, centered dialog holding `hosting`, for flows with no owning
    /// window (e.g. the software updater). The MessageSheet content fills the window under a
    /// transparent, title-less title bar, so it reads as the same panel a document-modal sheet
    /// would — just standing on its own rather than latched onto whatever window is frontmost.
    @MainActor
    private static func fillStandalone<Content: View>(_ window: NSWindow, with hosting: NSHostingView<Content>) {
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        // A document-modal sheet inherits its light/dark appearance from the parent window; a
        // detached dialog has no window to inherit from, so force it from the global config style
        // (the same source every Deepscape window uses). This drives the hosted SwiftUI content's
        // colorScheme too, so MessageSheet renders for the right theme.
        window.appearance = AppSettings.shared.globalTheme.appearance
        // Under `.fullSizeContentView` the hosting view reserves a safe-area inset the height of the
        // (invisible) title bar, which would push the content down and add a gap.
        hosting.safeAreaRegions = []
        let measuring = NSHostingController(rootView: hosting.rootView)
        (measuring.view as? NSHostingView<Content>)?.safeAreaRegions = []
        // Neither of the hosting view's own sizes fits text that wraps: its fitting height is for
        // unwrapped lines, and the minimum height it would force on the window is for its narrowest
        // width. So take its width, ask for the height at that width, and turn its sizing off.
        let width = hosting.fittingSize.width
        hosting.sizingOptions = []
        window.contentView = hosting
        // Before centering, which goes by the window's size; `center()` already biases slightly
        // above the vertical center, matching the About dialog.
        window.setContentSize(measuring.sizeThatFits(in: NSSize(width: width, height: 0)))
        window.center()
    }
}

/// Lets one click press a button of a floating dialog, which isn't the key window. A click right as
/// the dialog appears was aimed at what it covered, so it only selects the dialog.
private final class FloatingDialogView<Content: View>: NSHostingView<Content> {
    private let shownAt = Date()

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        Date().timeIntervalSince(shownAt) > 0.5
    }
}
