//
//  WebView+WindowFrame.swift
//  Deepscape
//
//  WKUIDelegate support for window.outerWidth / outerHeight / screenX / screenY. A bare
//  WKWebView without this method reports the window frame as zero, which breaks pages that
//  derive browser zoom from outerWidth / innerWidth: a ratio of 0 reads as the lowest zoom
//  step, and a page that scales devicePixelRatio by it renders its canvas at a fraction of
//  the resolution, blurry.
//
//  The method is private WebKit API (WKUIDelegatePrivate).
//

import AppKit
import WebKit

extension WebView.Coordinator {

    /// Reports the pane's own frame in screen coordinates, so outerWidth / innerWidth matches
    /// the page zoom wherever the pane sits in the window.
    @objc(_webView:getWindowFrameWithCompletionHandler:)
    func _webView(_ webView: WKWebView, getWindowFrame completionHandler: @escaping (CGRect) -> Void) {
        guard let window = webView.window else { completionHandler(.zero); return }
        completionHandler(window.convertToScreen(webView.convert(webView.bounds, to: nil)))
    }
}
