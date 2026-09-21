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
        source: jsSource,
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

    private static let jsSource = """
    (function () {
      // One delegated listener set per frame. mouseover/out bubble, so a single pair on the
      // document catches every link without per-element wiring, and survives DOM churn.
      var last;
      function post(href) {
        if (href === last) return;             // collapse repeats from nested spans
        last = href;
        try { window.webkit.messageHandlers.linkHover.postMessage(href == null ? null : href); } catch (e) {}
      }
      function linkFor(node) {
        var a = node && node.closest ? node.closest('a[href]') : null;
        if (!a) return null;
        // `a.href` is the browser-resolved absolute URL (honors <base> and relative paths).
        // Skip pure in-page anchors and javascript: so the bar doesn't flicker on them.
        var h = a.href || '';
        if (!h || h.charAt(0) === '#' || h.indexOf('javascript:') === 0) return null;
        return h;
      }
      document.addEventListener('mouseover', function (e) { post(linkFor(e.target)); }, true);
      document.addEventListener('mouseout', function (e) {
        // Leaving a link for a non-link clears; moving link→link is handled by mouseover.
        if (!linkFor(e.relatedTarget)) post(null);
      }, true);
      // Keyboard focus mirrors hover, matching real browsers' status bar.
      document.addEventListener('focusin', function (e) { post(linkFor(e.target)); }, true);
      document.addEventListener('focusout', function () { post(null); }, true);
      // A scrolled/hidden/unloaded page must not leave a stale URL pinned.
      window.addEventListener('scroll', function () { post(null); }, true);
      document.addEventListener('visibilitychange', function () { if (document.hidden) post(null); });
      window.addEventListener('pagehide', function () { post(null); });
    })();
    """
}
