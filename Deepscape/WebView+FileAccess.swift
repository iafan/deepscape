//
//  WebView+FileAccess.swift
//  Deepscape
//
//  A local (file://) page reaching for files outside the folder it may read. WebKit would block
//  them silently (a style or video) or with an error page (a link), so the tab asks instead
//  whether the page may read a wider folder (`FileAccessApproval`), and on Allow loads again
//  with it. Grants and refusals live in `FileAccessGrants`.
//

import WebKit

extension WebView.Coordinator {
    static let sandboxMessage = "The file is outside the page\u{2019}s sandbox"
    static let sandboxNote = "A local page can load files only from the folder it was opened from "
        + "and the folders inside it."

    /// The local page showing, if any, and the real folder its process may read.
    private var localPage: (page: URL, readable: URL)? {
        guard let page = committedURL, page.isFileURL else { return nil }
        return (page, FileAccessGrants.realPath(fileReadAccess ?? page.deletingLastPathComponent()))
    }

    // MARK: - Links

    /// Takes over a navigation to an existing file outside the folder the page may read that
    /// reaches the policy check, before WebKit fails it (see `openOutsideFile`). A frame's file
    /// is one of the page's files, and asks like a blocked style or video. Returns whether the
    /// navigation must be cancelled.
    func interceptOutsideFileNavigation(_ action: WKNavigationAction, in webView: WKWebView) -> Bool {
        guard let target = action.request.url, target.isFileURL, let local = localPage,
              FileManager.default.fileExists(atPath: FileAccessGrants.realPath(target).path),
              !FileAccessGrants.contains(local.readable.path, FileAccessGrants.realPath(target).path)
        else { return false }
        guard let frame = action.targetFrame else { return false }
        guard frame.isMainFrame else {
            handleBlockedFiles([target])
            return false
        }
        openOutsideFile(target, from: local.page, in: webView)
        return true
    }

    /// A link to a local file outside the page's folder, which the page script took over from
    /// WebKit (see `FileAccessBridge`). WebKit checks such a link against the page's folder as
    /// text and drops it unless the target's path merely starts with the folder's, so most
    /// never reach `interceptOutsideFileNavigation`.
    func followOutsideLink(_ target: URL) {
        guard let local = localPage, let webView = wkWebView else { return }
        let path = FileAccessGrants.realPath(target).path
        guard FileManager.default.fileExists(atPath: path), !FileAccessGrants.contains(local.readable.path, path) else {
            // A file the tab may read already, or a missing one, loads as WebKit would have
            // loaded it, the missing one to "File not found".
            loadOutsideFile(target, readAccess: fileReadAccess ?? local.page.deletingLastPathComponent(), in: webView)
            return
        }
        openOutsideFile(target, from: local.page, in: webView)
    }

    /// Follows a link from `page` to a file outside the folder the tab may read: with a grant
    /// that covers it, else after asking, or to the sandbox error after a refusal.
    private func openOutsideFile(_ target: URL, from page: URL, in webView: WKWebView) {
        sessionLog("WebView: navigation to a file outside the page's sandbox – \(target.path)")
        let store = webView.configuration.websiteDataStore
        let granted = FileAccessGrants.shared.readAccessFolder(forPage: page, store: store)
        if FileAccessGrants.contains(FileAccessGrants.realPath(granted).path, FileAccessGrants.realPath(target).path) {
            loadOutsideFile(target, readAccess: granted, in: webView)
            return
        }
        guard let folder = FileAccessGrants.folderToRequest(page: page, files: [target]),
              !FileAccessGrants.shared.isRefused(page: page) else {
            showSandboxError(for: target)
            return
        }
        FileAccessApproval.request(page: page, readable: folder, store: store,
                                   window: webView.window) { [weak self, weak webView] granted in
            guard let self, let webView else { return }
            if granted {
                self.loadOutsideFile(target, readAccess: folder, in: webView)
            } else {
                self.showSandboxError(for: target)
            }
        }
    }

    /// The error page's "Allow Access…": asks again, even after a refusal this run, and opens
    /// the file on Allow.
    func requestFileAccess() {
        guard case .allowFileAccess = navigationError?.recovery, let target = navigationError?.failingURL,
              let local = localPage, let webView = wkWebView else { return }
        guard let folder = FileAccessGrants.folderToRequest(page: local.page, files: [target]) else { return }
        FileAccessApproval.request(page: local.page, readable: folder,
                                   store: webView.configuration.websiteDataStore,
                                   window: webView.window) { [weak self, weak webView] granted in
            guard granted, let self, let webView else { return }
            // Keep the page beneath hidden until the file commits, as a retry does (see `reload`).
            self.onRetryStarted?()
            self.navigationError = nil
            self.loadOutsideFile(target, readAccess: folder, in: webView)
        }
    }

    /// The recovery the sandbox error offers for `target`: asking, unless the folder to ask
    /// for would be too wide (see `FileAccessGrants.folderToRequest`).
    func sandboxRecovery(for target: URL) -> WebView.NavigationError.Recovery {
        guard let local = localPage,
              FileAccessGrants.folderToRequest(page: local.page, files: [target]) != nil
        else { return .unavailable }
        return .allowFileAccess
    }

    private func loadOutsideFile(_ target: URL, readAccess: URL, in webView: WKWebView) {
        explicitLoadPending = true
        WebView.load(target, in: webView, readAccess: readAccess)
    }

    /// Shows the sandbox error over the page for a navigation cancelled before it started, the
    /// way WebKit's own failure would (see `reportNavigationError`).
    private func showSandboxError(for target: URL) {
        navigationError = WebView.NavigationError(message: Self.sandboxMessage, detail: Self.sandboxNote,
                                                  isProvisional: true, failingURL: target,
                                                  recovery: sandboxRecovery(for: target))
    }

    // MARK: - Files on the page

    /// Asks for files the page failed to load that exist outside the folder it may read, and
    /// on Allow loads the page again with the wider folder.
    func handleBlockedFiles(_ files: [URL]) {
        guard let local = localPage, let webView = wkWebView else { return }
        let outside = files.map(FileAccessGrants.realPath).filter {
            !FileAccessGrants.contains(local.readable.path, $0.path)
                && FileManager.default.fileExists(atPath: $0.path)
        }
        guard !outside.isEmpty else { return }
        // A grant made since this page loaded (in another tab, say) needs only a load with it.
        // Loaded with it and still blocked, the page would only reload forever.
        let store = webView.configuration.websiteDataStore
        let granted = FileAccessGrants.realPath(
            FileAccessGrants.shared.readAccessFolder(forPage: local.page, store: store))
        if outside.allSatisfy({ FileAccessGrants.contains(granted.path, $0.path) }) {
            if granted != local.readable { WebView.load(local.page, in: webView) }
            return
        }
        guard let folder = FileAccessGrants.folderToRequest(page: local.page, files: outside) else {
            sessionLog("WebView: blocked files too far outside the page's folder to ask for – "
                + outside.map(\.path).joined(separator: ", "))
            return
        }
        if FileAccessGrants.shared.isRefused(page: local.page) { return }
        let page = local.page
        FileAccessApproval.request(page: page, readable: folder, store: store,
                                   window: webView.window) { [weak self, weak webView] granted in
            // The tab may have moved on while the question was up.
            guard granted, let self, let webView, self.committedURL == page else { return }
            WebView.load(page, in: webView)
        }
    }
}
