//
//  WebView+FileDrop.swift
//  Deepscape
//
//  Files dropped on a browser page open in new tabs — but only when the page doesn't take them
//  itself. WebKit offers a drop to the page first (a file input, an upload zone, an editor), and
//  only if nothing there accepts it does it fall back to loading the first file in place. That
//  decision is made in the web content process after AppKit's `performDragOperation` has already
//  returned, so the drop itself can't tell the two apart; the fallback load can. The web view
//  remembers the files of its last drop (`DeepscapeWebView.takeDroppedFiles`), and a main-frame
//  navigation to one of them is that fallback: it's cancelled and the files go to new tabs.
//
//  Over a document WebKit shows itself (an SVG or PDF opened from disk) there is no fallback
//  load: WebKit refuses the drag outright. The web view takes such a drag over and opens the
//  files directly (`DeepscapeWebView.takeOverIfRefused`).
//
//  Drops on whatever covers the page (an error or auth cover, an open card) never reach the web
//  view; its host takes those (`SurfaceHostView.onDropFiles`) and opens them the same way.
//

import WebKit

extension WebView.Coordinator {
    /// Whether `action` is WebKit's fallback load for a file drop the page didn't take. When it
    /// is, the dropped files are handed to `onOpenDroppedFiles` and the caller cancels the load.
    /// A drop of only folders is cancelled too, opening nothing — a folder can't be shown.
    func openDroppedFiles(for action: WKNavigationAction, in webView: WKWebView) -> Bool {
        guard let onOpenDroppedFiles, action.targetFrame?.isMainFrame ?? true,
              let url = action.request.url,
              let files = (webView as? DeepscapeWebView)?.takeDroppedFiles(loading: url)
        else { return false }
        sessionLog("WebView: page didn't take a drop of \(files.count) file(s) — opening in new tabs")
        if !files.isEmpty { onOpenDroppedFiles(files) }
        return true
    }
}
