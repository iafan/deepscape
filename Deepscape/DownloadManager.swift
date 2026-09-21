//
//  DownloadManager.swift
//  Deepscape
//

import WebKit

class DownloadManager: NSObject, WKDownloadDelegate {

    // MARK: - User Scripts

    /// Returns user scripts for blob download interception.
    static func userScripts() -> [WKUserScript] {
        let blobScript = WKUserScript(
            source: """
                (function() {
                    document.addEventListener('click', function(e) {
                        var anchor = e.target.closest('a[href^="blob:"]');
                        if (!anchor) return;
                        e.preventDefault();
                        e.stopPropagation();
                        var blobURL = anchor.href;
                        var filename = anchor.download || 'download';
                        fetch(blobURL)
                            .then(function(r) { return r.blob(); })
                            .then(function(blob) {
                                var reader = new FileReader();
                                reader.onload = function() {
                                    var a = document.createElement('a');
                                    a.href = reader.result;
                                    a.download = filename;
                                    document.body.appendChild(a);
                                    a.click();
                                    document.body.removeChild(a);
                                };
                                reader.readAsDataURL(blob);
                            })
                            .catch(function(err) {
                                console.error('Blob download failed:', err);
                            });
                    }, true);
                })();
                """,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        )
        return [blobScript]
    }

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
