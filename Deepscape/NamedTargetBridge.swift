//
//  NamedTargetBridge.swift
//  Deepscape
//
//  Receives named-target opens from a page — a click on `<a target="name">`, or
//  `window.open(url, "name", features)` — and hands them to `SurfaceRegistry.openInTarget`,
//  which loads the URL into the pane with that name (see `NamedTarget`). WebKit's own
//  handling can't do this: it forgets a named window when the page or app goes away, and
//  exposes no name for `createWebViewWith` to route by, so an injected script
//  (`resources/injected-scripts/named-targets`) intercepts and posts here.
//
//  Trust decides how much a page gets. A trusted page — `deepscape:`, `file:`, or a plugin
//  app's own loopback page — gets `window.open` with its placement features, and any pane
//  URL. Any other site gets `<a target>` only, opening `http(s)` pages as tabs: its
//  `window.open` stays WebKit's popup, whose `window.opener` handle auth and payment flows
//  rely on.
//

import WebKit

final class NamedTargetBridge: NSObject, WKScriptMessageHandler {
    /// Called with a validated open: the URL, the target name, and how to create the pane.
    var onOpen: ((_ url: URL, _ name: String, _ features: TargetFeatures) -> Void)?

    /// Whether the page is a plugin app's, trusted on its loopback origin. Set at creation.
    var trustsAppPage = false

    static let handlerName = "namedTarget"

    static let userScript = makeUserScript(appPage: false)
    static let appPageUserScript = makeUserScript(appPage: true)

    private static func makeUserScript(appPage: Bool) -> WKUserScript {
        WKUserScript(
            source: JSPreprocessor.loadScript("named-targets", defines: ["APP_PAGE": appPage]),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true   // an embed can't drive its host's panes
        )
    }

    func userContentController(
        _ controller: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        // Any page script can post here directly, bypassing the injected listener, so every
        // field is checked as untrusted input.
        guard message.frameInfo.isMainFrame,
              let body = message.body as? [String: Any],
              let name = body["name"] as? String, Self.isValidName(name),
              let url = (body["url"] as? String).flatMap(URL.init(string:)),
              TargetContent(url: url) != nil else { return }
        let trusted = isTrusted(message.frameInfo)
        let viaOpen = body["via"] as? String == "open"
        if !trusted {
            // A site's window.open stays WebKit's popup, and a site can't open local files
            // or launch apps in a pane.
            guard !viaOpen, ["http", "https"].contains(url.scheme?.lowercased()) else { return }
        }
        // Placement comes only from window.open's features string; a link opens a tab.
        let features = trusted && viaOpen ? TargetFeatures(parsing: body["features"] as? String ?? "") : TargetFeatures()
        onOpen?(url, name, features)
    }

    private func isTrusted(_ frame: WKFrameInfo) -> Bool {
        guard let url = frame.request.url, let scheme = url.scheme?.lowercased() else { return false }
        if scheme == "deepscape" || scheme == "file" { return true }
        let host = url.host?.lowercased()
        return trustsAppPage && scheme == "http" && (host == "127.0.0.1" || host == "localhost")
    }

    /// A name the page could have meant as a pane: not a reserved `_…` keyword, and short
    /// plain text, since it's saved in the layout.
    private static func isValidName(_ name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix("_") && name.count <= 200
            && !name.unicodeScalars.contains { $0.properties.generalCategory == .control }
    }
}
