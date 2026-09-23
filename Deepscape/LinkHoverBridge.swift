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
        // A string is a hover; the JS sends `null` on leave, which arrives as NSNull. Anything
        // that isn't a plausible link URL clears the bar instead of showing it.
        onHover?((message.body as? String).flatMap(Self.linkURL))
    }

    /// `href` if it is a plausible link destination, else nil. Any page script can post to this
    /// handler directly, bypassing the injected listener, so this is what keeps the status bar
    /// from displaying arbitrary page-chosen text ("Your Mac is infected…"). A serialized
    /// `a.href` always has a scheme and never contains raw whitespace or control characters;
    /// `javascript:` is excluded here as it is in the listener. The check is deliberately
    /// looser than strict RFC 3986 parsing, which rejects characters (`{`, `|`, `^`) that WHATWG
    /// URL serialization legitimately leaves unescaped in a query.
    static func linkURL(_ href: String) -> String? {
        guard !href.isEmpty, !containsSpoofingCharacters(href),
              let scheme = URL(string: href)?.scheme?.lowercased(), scheme != "javascript"
        else { return nil }
        return href
    }

    /// The URL a status bar shows: the full address, scheme included, with percent-escapes
    /// decoded for readability. Returns nil for nil, so callers can map hover→status in one step.
    /// Escapes stay encoded when decoding would reveal whitespace, control or bidi-format
    /// characters: `%20`-padding or a `%E2%80%AE` right-to-left override could otherwise make
    /// one URL display as another.
    static func statusText(for href: String?) -> String? {
        guard let href else { return nil }
        guard let decoded = href.removingPercentEncoding, !containsSpoofingCharacters(decoded)
        else { return href }
        return decoded
    }

    /// Whether `text` has characters that can disguise how a URL reads: whitespace/newlines
    /// (push the real host out of view or fake a second line), controls, and Unicode format
    /// characters (category Cf — bidi overrides/isolates, zero-width joiners).
    private static func containsSpoofingCharacters(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            scalar.properties.isWhitespace
                || scalar.properties.generalCategory == .control
                || scalar.properties.generalCategory == .format
        }
    }
}
