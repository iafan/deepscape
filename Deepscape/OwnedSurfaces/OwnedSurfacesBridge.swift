//
//  OwnedSurfacesBridge.swift
//  Deepscape
//
//  The native side of `window.deepscape.surfaces` on a plugin app's page
//  (`resources/injected-scripts/owned-surfaces`), handing each request to the page's
//  `OwnedPanes`, which installs it. Only the app's own page may drive it: the main frame,
//  loaded from the app's current instance under its token. An iframe the page embeds, or a
//  site the page navigated to, is refused.
//

import WebKit

final class OwnedSurfacesBridge: NSObject, WKScriptMessageHandlerWithReply {
    static let handlerName = "ownedSurfaces"

    static let userScript = WKUserScript(
        source: JSPreprocessor.loadScript("owned-surfaces"),
        injectionTime: .atDocumentStart,
        forMainFrameOnly: true
    )

    private weak var panes: OwnedPanes?

    init(panes: OwnedPanes) {
        self.panes = panes
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        // Any page script can post here directly, bypassing the injected API, so every field is
        // checked as untrusted input.
        guard let panes, let page = panes.page, isAppPage(message.frameInfo, page),
              let body = message.body as? [String: Any], let op = body["op"] as? String else {
            replyHandler(nil, "Access denied")
            return
        }
        Task {
            do {
                replyHandler(try await handle(op, body, panes), nil)
            } catch {
                replyHandler(nil, error.localizedDescription)
            }
        }
    }

    private func handle(_ op: String, _ body: [String: Any], _ panes: OwnedPanes) async throws -> Any? {
        switch op {
        case "attach":
            panes.pageAttached()
            return nil
        case "list":
            return panes.reclaimAll().map(Self.describe)
        default:
            break
        }
        guard let key = body["key"] as? String, !key.isEmpty, key.count <= 200 else {
            throw OwnedSurfaceError.invalidRequest("Invalid surface key")
        }
        switch op {
        case "open":
            let url = (body["url"] as? String).flatMap(URL.init(string:))
            return Self.describe(try await panes.open(key: key, url: url))
        case "get":
            // NSNull reaches the page as null; a nil reply would be undefined.
            return panes.reclaim(key).map(Self.describe) ?? NSNull()
        default:
            break
        }
        guard let pane = panes.reclaim(key) else { throw OwnedSurfaceError.unknownKey(key) }
        switch op {
        case "focus":
            try pane.focus()
        case "show":
            try pane.show(Self.placement(body), focus: body["focus"] as? Bool ?? false)
        case "hide":
            pane.hide()
        case "call":
            guard let name = body["name"] as? String, let args = body["args"] as? String else {
                throw OwnedSurfaceError.invalidRequest("Invalid call")
            }
            return try await pane.call(name, argsJSON: args)
        case "navigate":
            guard let url = (body["url"] as? String).flatMap(URL.init(string:)) else {
                throw OwnedSurfaceError.unsupportedURL
            }
            try pane.navigate(to: url)
        case "reload":
            pane.reload()
        case "close":
            pane.close()
        default:
            throw OwnedSurfaceError.invalidRequest("Unknown operation \(op)")
        }
        return nil
    }

    /// A pane as the page's handles are built from it.
    private static func describe(_ pane: OwnedPane) -> [String: Any] {
        var result: [String: Any] = ["key": pane.key, "shown": pane.isShown]
        if let url = pane.url { result["url"] = url.absoluteString }
        return result
    }

    /// Where `show` puts a pane: `{ split: "right" }` (or `left`, `above`, `below`),
    /// `{ window: true }`, or a tab beside the owner's when neither is given.
    private static func placement(_ body: [String: Any]) throws -> TargetFeatures.Placement {
        if let split = body["split"] as? String {
            guard let edge = TargetFeatures.Edge(rawValue: split) else {
                throw OwnedSurfaceError.invalidRequest("Unknown split edge \"\(split)\"")
            }
            return .split(edge)
        }
        return body["window"] as? Bool == true ? .window : .tab
    }

    /// The frame is the page's main frame, showing a page of the app's current instance.
    private func isAppPage(_ frame: WKFrameInfo, _ page: AppPage) -> Bool {
        guard frame.isMainFrame, let base = page.baseURL, let url = frame.request.url else { return false }
        let root = base.absoluteString.hasSuffix("/") ? base.absoluteString : base.absoluteString + "/"
        return url.absoluteString.hasPrefix(root)
    }
}
