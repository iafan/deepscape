//
//  DeepscapeWebView.swift
//  Deepscape
//
//  A WKWebView subclass that observes its own context menu so the host can tell an
//  explicit "Open Link in New Window" apart from a page-driven `target="_blank"` /
//  `window.open`. All three route through the same `createWebViewWith` UI-delegate
//  callback with no distinguishing field, but only the context-menu item exists while a
//  link menu is open — so a `createWebViewWith` that fires then is the user's explicit
//  request, which the coordinator turns into a real new window instead of a tab.
//
//  It also takes the keys and menu actions that act on the page as a whole: Esc stops a load
//  (`keyDown`) and File → Print… prints it (`printDocument`). It tracks file drops, so files
//  the page doesn't take open in new tabs (`WebView+FileDrop.swift`).
//

import WebKit
import AppKit

final class DeepscapeWebView: WKWebView {
    /// Called with `true` when a link context menu offering "Open Link in New Window" opens,
    /// and `false` when it closes. The coordinator uses it to gate the new-window path in
    /// `createWebViewWith`.
    var onLinkContextMenu: ((_ open: Bool) -> Void)?

    /// Pending "clear the flag" work scheduled at menu close, cancelable so a new menu opening
    /// doesn't get clobbered by the previous menu's clear.
    private var clearWork: DispatchWorkItem?

    /// Whether a menu item is one of WebKit's "Open … in New Window" actions (link, image,
    /// frame, media). Matched by identifier — stable across versions and locale-independent,
    /// unlike the item's title. These are the only default menu items that route through
    /// `createWebViewWith`, so their presence marks a menu whose new-view action is explicit.
    private static func opensInNewWindow(_ item: NSMenuItem) -> Bool {
        guard let id = item.identifier?.rawValue else { return false }
        return id.hasPrefix("WKMenuItemIdentifier") && id.hasSuffix("InNewWindow")
    }

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        clearWork?.cancel()   // a fresh menu supersedes any pending clear from the last one
        let offers = menu.items.contains(where: Self.opensInNewWindow)
        onLinkContextMenu?(offers)
    }

    override func didCloseMenu(_ menu: NSMenu, with event: NSEvent?) {
        super.didCloseMenu(menu, with: event)
        // The "Open Link in New Window" action's `createWebViewWith` is dispatched a runloop
        // turn or two AFTER this close, so clearing immediately would wipe the flag before it's
        // read. Clear after a short delay instead — long enough to cover that latency, short
        // enough that a later page-driven popup isn't misread as the menu action. `createWebViewWith`
        // still consumes the flag the moment it uses it, so this only cleans up the
        // menu-dismissed-without-choosing case (Copy Link, Escape).
        clearWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.onLinkContextMenu?(false) }
        clearWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    /// Called when Esc should stop the page's load; the coordinator wires it to `stopLoading`.
    var onStopLoading: (() -> Void)?

    /// Esc stops a load in flight, as in Safari and Chrome, and is consumed so the page doesn't
    /// also act on it. With nothing loading it goes to the page as usual. Modified Esc passes
    /// through — ⌥Esc is the leader key.
    override func keyDown(with event: NSEvent) {
        let isPlainEscape = event.keyCode == 53
            && event.modifierFlags.isDisjoint(with: [.command, .control, .option, .shift])
        if isPlainEscape, isLoading, let onStopLoading {
            onStopLoading()
            return
        }
        super.keyDown(with: event)
    }

    /// File → Print… (⌘P). The menu item targets First Responder with AppKit's standard
    /// `printDocument:` selector, so implementing it here is what enables the item while a browser
    /// surface is focused. Prints the top-level document through the same path as a page's own
    /// `window.print()` (see `WebView+Print.swift`): the injected `__dsPrint` reports the `@page`
    /// size, then fires the native print SPI. `__dsPrint` is used over `window.print` so a page
    /// that replaced `window.print` still prints; `window.print` is the fallback for a frame the
    /// probe script didn't reach.
    @objc func printDocument(_ sender: Any?) {
        evaluateJavaScript("window.__dsPrint ? window.__dsPrint() : window.print()", completionHandler: nil)
    }

    // MARK: File drop

    /// The tab's handler for dropped files (`WebView.Coordinator.onOpenDroppedFiles`), read at
    /// drag time. Absent, or yielding nil, where WebKit keeps its own drop handling — an app page.
    var fileDropHandler: (() -> (([URL]) -> Void)?)?

    /// The last drop's file URLs — `dropped`, everything WebKit might load, matched against
    /// its fallback load; `files`, the ones a tab can show (no folders), opened instead — while
    /// that load may still come (see `WebView+FileDrop.swift`). Short-lived: a page that took
    /// the drop never loads, so a stale record would otherwise linger to the next drag.
    private var pendingFileDrop: (dropped: [URL], files: [URL], at: Date)?

    /// How long after a drop its fallback load is still recognized. The load follows within a
    /// round trip to the web content process; this only bounds a record whose load never comes.
    private static let fileDropLoadWindow: TimeInterval = 2

    /// Whether WebKit's latest answer for the drag in progress refuses it. WebKit refuses a
    /// drop it would neither give the page nor load — over a document it shows itself, such as
    /// an SVG or PDF opened from disk — and the drop is then taken over and opened in new tabs.
    private var webKitRefusesDrop = false

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        pendingFileDrop = nil
        return takeOverIfRefused(super.draggingEntered(sender), sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        takeOverIfRefused(super.draggingUpdated(sender), sender)
    }

    /// WebKit's `operation` for the drag, or `.copy` when WebKit refuses a drag carrying files
    /// this tab can open itself.
    private func takeOverIfRefused(_ operation: NSDragOperation, _ sender: NSDraggingInfo) -> NSDragOperation {
        webKitRefusesDrop = operation.isEmpty
        guard webKitRefusesDrop, fileDropHandler?() != nil,
              !sender.draggingPasteboard.droppedFileURLs(foldersIncluded: false).isEmpty
        else { return operation }
        return .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let pasteboard = sender.draggingPasteboard
        if webKitRefusesDrop, let handler = fileDropHandler?() {
            let files = pasteboard.droppedFileURLs(foldersIncluded: false)
            if !files.isEmpty {
                // WebKit is still tracking the drag; end it as one that left, so the page
                // receives no drop.
                super.draggingExited(sender)
                sessionLog("DeepscapeWebView: WebKit refused a drop of \(files.count) file(s) — opening in new tabs")
                handler(files)
                return true
            }
        }
        let dropped = pasteboard.droppedFileURLs(foldersIncluded: true)
        pendingFileDrop = dropped.isEmpty ? nil
            : (dropped, pasteboard.droppedFileURLs(foldersIncluded: false), Date())
        return super.performDragOperation(sender)
    }

    /// The openable files of a recent drop when `url` — a load about to start — is one of the
    /// dropped ones, i.e. WebKit's fallback for a drop the page didn't take. Claims the record,
    /// so it answers once. nil for any other load.
    func takeDroppedFiles(loading url: URL) -> [URL]? {
        guard url.isFileURL, let drop = pendingFileDrop,
              Date().timeIntervalSince(drop.at) < Self.fileDropLoadWindow,
              drop.dropped.contains(where: { $0.standardizedFileURL.path == url.standardizedFileURL.path })
        else { return nil }
        pendingFileDrop = nil
        return drop.files
    }
}
