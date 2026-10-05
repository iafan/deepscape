//
//  PageFind.swift
//  Deepscape
//
//  Find in page for web surfaces. The search lives in an injected content script exposing
//  `window.__dsFind` (`find`, `findNext`, `findPrev`, returning `{total, selected, capped}`,
//  and `clear`), which `TabViewStore+Find` drives for the find bar, passing the theme's match
//  colors (`MatchColors`) with every call. The script draws its own match boxes on an overlay
//  rather than relying on WebKit's highlight painting (see the script's header).
//
//  The script runs in an ISOLATED content world (`world`), so a page's scripts can't restyle
//  the overlay, read the query, or replace the provider — mirrors HintNavigation. A plugin
//  app's page that brings its own `window.deepscapeFindProvider` (docs/webapi/plugin-apps.md) is
//  asked first, in the page world; see `TabViewStore.webFind`.
//

import WebKit

enum PageFind {
    /// The isolated world the content script and every `__dsFind` call share.
    static let world = WKContentWorld.world(name: "DeepscapeFind")

    /// Injected into the main frame only: the find bar searches the top-level document.
    static let userScript = WKUserScript(
        source: JSPreprocessor.loadScript("find"),
        injectionTime: .atDocumentStart,
        forMainFrameOnly: true,
        in: world
    )
}
