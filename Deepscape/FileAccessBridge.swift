//
//  FileAccessBridge.swift
//  Deepscape
//
//  Tells the tab what a local (file://) page tried to reach outside its sandbox (see
//  WebView+FileAccess.swift), which WebKit doesn't tell the app itself: the files the page
//  failed to load, caught by an injected listener on the elements' load errors, and the links
//  to local files outside the page's folder the user follows, which WebKit would drop inside
//  the page's process. Script and handler live in an isolated world, so a page can't post
//  addresses of its own choosing to raise the question.
//

import WebKit

final class FileAccessBridge: NSObject, WKScriptMessageHandler {
    /// Called with the files reported since the last call. Batched, so a page whose styles and
    /// videos fail a moment apart asks once for a folder holding them all.
    var onBlockedFiles: (([URL]) -> Void)?

    /// Called with a link to a local file outside the page's folder that the user followed;
    /// the script has kept WebKit from following it.
    var onOutsideLink: ((URL) -> Void)?

    static let handlerName = "fileAccess"
    static let world = WKContentWorld.world(name: "DeepscapeFileAccess")

    static let userScript = WKUserScript(
        source: JSPreprocessor.loadScript("file-access"),
        injectionTime: .atDocumentStart,
        forMainFrameOnly: true,
        in: world
    )

    private var reported: [URL] = []
    private let batcher = Debouncer(delay: 0.3)

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let body = message.body as? [String: Any],
              let string = body["url"] as? String, let url = URL(string: string), url.isFileURL else { return }
        switch body["type"] as? String {
        case "link":
            onOutsideLink?(url)
        case "blocked":
            reported.append(url)
            batcher.debounce(key: "report") { [weak self] in
                guard let self, !self.reported.isEmpty else { return }
                let files = self.reported
                self.reported = []
                self.onBlockedFiles?(files)
            }
        default:
            break
        }
    }
}
