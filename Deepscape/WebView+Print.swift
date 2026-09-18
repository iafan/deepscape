//
//  WebView+Print.swift
//  Deepscape
//
//  Printing support for browser tabs. WKWebView's public API has no callback for a page's
//  `window.print()` — it fires nothing and shows no panel — so we implement WebKit's private
//  `_webView:printFrame:…` UI-delegate SPI, the native hook WebKit dispatches `window.print()`
//  to. It hands us the frame that called print, which we print via WebKit's private per-frame
//  operation `_printOperationWithPrintInfo:forFrame:` so a `window.print()` from an iframe prints
//  only that frame's document (a top-frame call prints the whole page), matching a real browser.
//
//  Both are undocumented but long-stable, and used defensively: the frame handle is treated as an
//  opaque object (never dereferenced), the delegate selectors are matched exactly, and the
//  per-frame operation is used only when the web view responds to it — falling back to the public
//  whole-view `printOperation(with:)` otherwise. So a future macOS that renamed or re-signed
//  either SPI degrades (the print button does nothing, or prints the whole page) rather than
//  crashing.
//
//  The panel is run as a sheet over the tab's window so it's modal to just that tab — mirroring
//  how the JS dialogs and file picker attach to their pane (see WebView+JavaScriptDialogs).
//

import WebKit
import AppKit

extension WebView.Coordinator {

    /// Current WebKit: carries the first page's size and a completion handler that must be
    /// called once printing finishes, so the web process's blocking `window.print()` can return.
    @objc(_webView:printFrame:pdfFirstPageSize:completionHandler:)
    func _webView(_ webView: WKWebView, printFrame frame: Any,
                  pdfFirstPageSize size: CGSize, completionHandler: @escaping () -> Void) {
        defer { completionHandler() }
        presentPrintPanel(for: webView, frame: frame)
    }

    /// Older WebKit: fire-and-forget, no completion handler.
    @objc(_webView:printFrame:)
    func _webView(_ webView: WKWebView, printFrame frame: Any) {
        presentPrintPanel(for: webView, frame: frame)
    }

    /// Show the standard macOS print panel for the frame that called `window.print()`.
    /// Presented as a sheet on the tab's window so it's modal to just this tab; an unhosted
    /// view with no window runs it app-modal instead.
    private func presentPrintPanel(for webView: WKWebView, frame: Any) {
        debugLog("WebView: printing \(webView.url?.absoluteString ?? "?")")
        // Copy the shared print info so per-print tweaks don't mutate the app-wide default.
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.horizontalPagination = .automatic
        info.verticalPagination = .automatic
        let operation = printOperation(for: webView, frame: frame, info: info)
        operation.showsPrintPanel = true
        operation.showsProgressPanel = true
        if let window = webView.window {
            operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
        } else {
            operation.run()
        }
    }

    /// A print operation scoped to the calling frame via WebKit's private
    /// `_printOperationWithPrintInfo:forFrame:`, so an iframe's `window.print()` prints only that
    /// frame. Falls back to the public whole-view operation when that SPI is absent or returns
    /// nothing — guarded by `responds(to:)`, so an SPI that's gone just takes the fallback.
    private func printOperation(for webView: WKWebView, frame: Any, info: NSPrintInfo) -> NSPrintOperation {
        let selector = NSSelectorFromString("_printOperationWithPrintInfo:forFrame:")
        if webView.responds(to: selector),
           let result = webView.perform(selector, with: info, with: frame)?.takeUnretainedValue() as? NSPrintOperation {
            return result
        }
        return webView.printOperation(with: info)
    }
}
