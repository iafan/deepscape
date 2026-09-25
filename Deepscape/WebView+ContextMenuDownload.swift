//
//  WebView+ContextMenuDownload.swift
//  Deepscape
//
//  Downloads started from WebKit's own context menu ("Download Image", "Download Linked File").
//  These don't go through navigation policy, so neither `navigationAction:didBecome:` nor
//  `navigationResponse:didBecome:` fires. WebKit instead reports the new `WKDownload` through the
//  private `_webView:contextMenuDidCreateDownload:` UI-delegate SPI. A download with no delegate is
//  never asked for a destination, so without this hook the menu item silently does nothing.
//
//  Like the print SPI (see WebView+Print.swift), the selector is matched exactly and only
//  attaches `DownloadManager` — a WebKit that stops calling it degrades to the item doing nothing.
//

import WebKit

extension WebView.Coordinator {

    @objc(_webView:contextMenuDidCreateDownload:)
    func _webView(_ webView: WKWebView, contextMenuDidCreateDownload download: WKDownload) {
        sessionLog("WebView: context menu created download – \(Self.redactedURL(download.originalRequest?.url))")
        downloadManager.attachToDownload(download)
    }
}
