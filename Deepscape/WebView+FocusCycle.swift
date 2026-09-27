//
//  WebView+FocusCycle.swift
//  Deepscape
//
//  Keeps Tab traversal inside a browser tab (the `tabCyclesWithinTab` setting): the address
//  field (while the URL bar is shown) and the page form one cycle. When Tab runs past the page's
//  first or last focusable element, WebKit hands focus back to the host through the private
//  `_webView:takeFocus:` UI-delegate SPI. Without a delegate it calls
//  `selectKeyViewFollowingView:` on the window, which walks the window-wide key-view loop into
//  whatever control is laid out next (another pane, the tab bar).
//
//  Like the print SPI (see WebView+Print.swift), the selector is matched exactly — a WebKit that
//  stops calling it degrades to the window-wide traversal.
//

import AppKit
import WebKit

extension WebView.Coordinator {

    /// `_WKFocusDirection`: 0 is backward (Shift-Tab off the first element), 1 is forward.
    @objc(_webView:takeFocus:)
    func _webView(_ webView: WKWebView, takeFocus direction: Int) {
        let forward = direction != 0
        guard AppSettings.shared.tabCyclesWithinTab.boolValue else {
            // Implementing the SPI suppresses WebKit's own fallback, so replay it.
            if forward {
                webView.window?.selectKeyView(following: webView)
            } else {
                webView.window?.selectKeyView(preceding: webView)
            }
            return
        }
        if let addressBar {
            addressBar.requestAddressFocus()
        } else {
            enterPage(forward: forward)
        }
    }

    /// Focus the page at its first focusable element (`forward`) or its last. WebKit picks the
    /// element from the window's `keyViewSelectionDirection` when the web view becomes first
    /// responder, so the web view is entered through `selectKeyView(following:/preceding:)` —
    /// a plain `makeFirstResponder` would restore the previously focused element instead,
    /// leaving focus stuck on the element Tab just ran off. This keeps WebKit's own tab order
    /// (frames, shadow roots, `tabindex`) rather than re-deriving it in script.
    func enterPage(forward: Bool) {
        guard let webView = wkWebView, let window = webView.window,
              let anchor = webView.superview else { return }
        // Already first responder: becoming it again is a no-op, so resign to let the page
        // take initial focus afresh.
        if window.firstResponder === webView {
            window.makeFirstResponder(nil)
        }
        // A temporary two-view loop around the non-focusable container, so the anchor's next
        // (and previous) valid key view is the web view. Restored afterwards so the window's
        // own loop through the web view is left as it was.
        let savedAnchorNext = anchor.nextKeyView
        let savedWebViewNext = webView.nextKeyView
        anchor.nextKeyView = webView
        webView.nextKeyView = anchor
        if forward {
            window.selectKeyView(following: anchor)
        } else {
            window.selectKeyView(preceding: anchor)
        }
        webView.nextKeyView = savedWebViewNext
        anchor.nextKeyView = savedAnchorNext
    }
}
