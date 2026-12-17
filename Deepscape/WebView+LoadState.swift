//
//  WebView+LoadState.swift
//  Deepscape
//
//  Tracks the main-frame load that hasn't committed yet, so a stalled load can be stopped,
//  retried and called out. Until a server responds there is no new back-forward item, and
//  WebKit's own `reload()` targets the committed one: on a tab with no committed page it does
//  nothing at all, and over an older page it reloads that page instead of the one being waited
//  on. Re-issuing the uncommitted URL is what makes ⌘R work on a load that hangs before any
//  response (a dead pooled connection that only gives up at the 60 s request timeout).
//

import Foundation
import WebKit

extension WebView.Coordinator {

    /// How long a main-frame load may wait for its first response before it's called out as
    /// stalled (`isLoadStalled`). Well under the 60 s request timeout, yet past an ordinary slow
    /// server, so the notice only appears on a load that's worth retrying.
    static let loadStallDelay: TimeInterval = 10

    /// The URL a reload re-issues directly instead of reloading the committed page: a failed
    /// load's address, else a load still waiting on its first response or one stopped before it.
    var retryURL: URL? { navigationError?.failingURL ?? uncommittedLoad?.url }

    /// Whether a reload has anything to act on — a load to retry, or a committed page.
    var canReload: Bool {
        retryURL != nil || wkWebView?.backForwardList.currentItem != nil
    }

    /// A main-frame load started (`didStartProvisionalNavigation`): it becomes the retry target
    /// and arms the stall timer.
    func noteLoadStarted(_ navigation: WKNavigation?, url: URL?) {
        stopRequested = false
        uncommittedLoad = (navigation, url)
        armStallTimer(for: navigation)
    }

    /// A server redirect is a response, so the wait for the destination starts over.
    func noteLoadRedirected(_ navigation: WKNavigation?, url: URL?) {
        guard let load = uncommittedLoad, load.navigation === navigation else { return }
        uncommittedLoad = (navigation, url)
        armStallTimer(for: navigation)
    }

    /// The page committed: nothing is left to retry, and `committedURL` is where reload goes.
    func noteLoadCommitted() {
        uncommittedLoad = nil
        clearStall()
    }

    /// A main-frame load ended without committing. A load the user stopped keeps its URL, so
    /// reload re-attempts it — the tab may have nothing committed to fall back on. Any other
    /// ending drops it: a surfaced failure carries its own `failingURL`, and a superseded,
    /// download-diverted or blocked load isn't one the user is waiting on. Matched by navigation,
    /// so the cancellation of a load a retry replaced can't clear the retry's own entry.
    func noteLoadEnded(_ navigation: WKNavigation?, error: Error) {
        guard let load = uncommittedLoad, load.navigation === navigation else { return }
        let nsError = error as NSError
        let stopped = stopRequested
            && nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled
        uncommittedLoad = stopped ? (nil, load.url) : nil
        stopRequested = false
        clearStall()
    }

    /// Stop the current load (Esc on the page, the URL bar's Stop button, View → Stop Loading).
    /// Stopping a load that hasn't committed leaves its URL as the retry target (see
    /// `noteLoadEnded`).
    func stopLoading() {
        guard let webView = wkWebView, webView.isLoading else { return }
        sessionLog("WebView: stopped loading – \(Self.redactedURL(webView.url))")
        stopRequested = uncommittedLoad?.navigation != nil
        clearStall()
        webView.stopLoading()
    }

    @discardableResult
    func reload() -> Bool { reload(fromOrigin: false) }

    /// Trust the certificate the failed load was rejected for and retry it ("Continue Anyway").
    func acceptCertificateAndRetry() {
        guard case .acceptCertificate(let trust) = navigationError?.recovery,
              let url = navigationError?.failingURL,
              let host = url.host() else { return }
        let port = url.port ?? 443
        sessionLog("WebView: certificate accepted for \(host):\(port)")
        CertificateExceptions.shared.accept(trust, host: host, port: port)
        reload()
    }

    /// Open a file the page's sandbox kept it from loading ("Continue Anyway") as a page of its
    /// own: `WebView.load` grants it read access to its own folder, where following the link
    /// inherited only the linking page's folder.
    func openOutsideSandbox() {
        guard case .openOutsideSandbox = navigationError?.recovery,
              let url = navigationError?.failingURL else { return }
        sessionLog("WebView: opening outside the page's sandbox – \(url.path)")
        // Hide the page beneath until the file commits, as a retry does (see `reload`).
        onRetryStarted?()
        navigationError = nil
        loadUserRequested(url)
    }

    /// Reload bypassing the cache (Safari's "Reload From Origin"): re-fetch the main document
    /// and every subresource from the network, ignoring cached validators.
    @discardableResult
    func reloadFromOrigin() -> Bool { reload(fromOrigin: true) }

    /// Reload the tab, returning whether a load actually started. A load that never committed
    /// (see `retryURL`) is re-issued directly; otherwise the committed page reloads.
    private func reload(fromOrigin: Bool) -> Bool {
        guard let webView = wkWebView else { return false }
        if let retryURL {
            // Retrying a failed load: keep the current view hidden until the retry commits, so
            // clearing the error below doesn't flash the page underneath before a repeated
            // failure. Fire before clearing the error (which reveals that page).
            if navigationError != nil { onRetryStarted?() }
            navigationError = nil
            sessionLog("WebView: retrying uncommitted load – \(Self.redactedURL(retryURL))")
            let policy: URLRequest.CachePolicy = fromOrigin ? .reloadIgnoringLocalCacheData : .useProtocolCachePolicy
            webView.load(URLRequest(url: retryURL, cachePolicy: policy))
            return true
        }
        let started = fromOrigin ? webView.reloadFromOrigin() : webView.reload()
        return started != nil
    }

    private func armStallTimer(for navigation: WKNavigation?) {
        clearStall()
        let work = DispatchWorkItem { [weak self] in
            guard let self, let load = self.uncommittedLoad, load.navigation === navigation else { return }
            sessionLog("WebView: no response after \(Int(Self.loadStallDelay)) s – \(Self.redactedURL(load.url))")
            self.isLoadStalled = true
        }
        stallWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.loadStallDelay, execute: work)
    }

    private func clearStall() {
        stallWork?.cancel()
        stallWork = nil
        if isLoadStalled { isLoadStalled = false }
    }
}
