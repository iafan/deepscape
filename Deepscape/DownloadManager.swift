//
//  DownloadManager.swift
//  Deepscape
//

import WebKit

class DownloadManager: NSObject, WKDownloadDelegate {

    // MARK: - Navigation Decision Helpers

    func handleNavigationAction(
        _ navigationAction: WKNavigationAction,
        preferences: WKWebpagePreferences,
        decisionHandler: @escaping (WKNavigationActionPolicy, WKWebpagePreferences) -> Void
    ) {
        if navigationAction.shouldPerformDownload {
            decisionHandler(.download, preferences)
        } else {
            decisionHandler(.allow, preferences)
        }
    }

    func handleNavigationResponse(
        _ navigationResponse: WKNavigationResponse,
        decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
    ) {
        if !navigationResponse.canShowMIMEType {
            decisionHandler(.download)
            return
        }
        if let httpResponse = navigationResponse.response as? HTTPURLResponse,
           let disposition = httpResponse.value(forHTTPHeaderField: "Content-Disposition"),
           disposition.lowercased().hasPrefix("attachment") {
            decisionHandler(.download)
            return
        }
        decisionHandler(.allow)
    }

    func attachToDownload(_ download: WKDownload) {
        download.delegate = self
        sessionLog("DownloadManager: download started")
    }

    // MARK: - WKDownloadDelegate

    func download(
        _ download: WKDownload,
        decideDestinationUsing response: URLResponse,
        suggestedFilename: String
    ) async -> URL? {
        await MainActor.run {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = suggestedFilename
            panel.canCreateDirectories = true
            // Show the page's full file name; with Finder's "Show all filename extensions" off,
            // the panel hides the extension.
            panel.isExtensionHidden = false
            guard panel.runModal() == .OK else {
                sessionLog("DownloadManager: user cancelled save panel")
                return nil
            }
            sessionLog("DownloadManager: saving to \(panel.url?.path ?? "nil")")
            return panel.url
        }
    }

    func downloadDidFinish(_ download: WKDownload) {
        sessionLog("DownloadManager: download finished")
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        sessionLog("DownloadManager: download failed – \(error.localizedDescription)")
    }
}
