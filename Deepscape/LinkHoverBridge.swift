//
//  LinkHoverBridge.swift
//  Deepscape
//
//  Surfaces the destination of a hovered link to native, feeding the pane's status overlay
//  (see WebView.Coordinator.setStatus / WebViewContainer's status bubble) so a browser tab
//  shows the link address bottom-left, like Safari or Chrome.
//
//  WKWebView has no hover hook — the legacy WebView's `mouseDidMoveOverElement` didn't
//  survive into WKWebView — so an injected listener does the hit-testing and posts the
//  resolved URL here. Fire-and-forget: it grants no capability, so there's no consent gate,
//  only the cross-origin frame guard every bridge shares. Injection is gated by the
//  `showLinkURLOnHover` setting (see WebView.addAllScripts), read live so a fresh page
//  reflects the current setting — mirrors MediaCaptureShim.
//

import WebKit

final class LinkHoverBridge: NSObject, WKScriptMessageHandler {
    /// Called with the resolved absolute URL string while a link is hovered/focused, and nil
    /// when the pointer leaves it (or the page scrolls / hides). Wired to the coordinator,
    /// which relays it into the status overlay.
    var onHover: ((String?) -> Void)?

    /// The page's top URL, for the cross-origin frame guard (an embed can't drive the status
    /// bar of the page that framed it). Set alongside the other bridges' `webView`.
    weak var webView: WKWebView?

    static let handlerName = "linkHover"

    static let userScript = WKUserScript(
        source: JSPreprocessor.loadScript("link-hover"),
        injectionTime: .atDocumentStart,
        forMainFrameOnly: false   // report hovers inside iframes too
    )

    func userContentController(
        _ controller: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        guard WebFrameGuards.isAllowed(message.frameInfo, topURL: webView?.url) else { return }
        // A string is a hover; the JS sends `null` on leave, which arrives as NSNull.
        let href = message.body as? String
        onHover?(href?.isEmpty == true ? nil : href)
    }

    /// The URL a status bar shows: the full address, scheme included, with percent-escapes
    /// decoded for readability. Returns nil for nil, so callers can map hover→status in one step.
    static func statusText(for href: String?) -> String? {
        guard let href else { return nil }
        return href.removingPercentEncoding ?? href
    }
}
