//
//  WebFrameGuards.swift
//  Deepscape
//
//  Shared frame gating for the native-backed web API bridges (File System Access,
//  Notifications, …). A native capability must never be reachable from a cross-origin
//  embed (ad, tracker, iframe) or from a plaintext page, so every bridge applies the
//  same two checks before acting. Kept in one place so the rule can't drift between
//  bridges.
//

import WebKit

enum WebFrameGuards {

    /// Whether the requesting frame may use a native API. The main frame always may;
    /// a nested frame may only when its origin matches the top document's, so a
    /// cross-origin embed cannot reach native capabilities. `topURL` is the hosting
    /// web view's current URL.
    static func isAllowed(_ frame: WKFrameInfo, topURL: URL?) -> Bool {
        if frame.isMainFrame { return true }
        guard let top = topURL else { return false }
        let origin = frame.securityOrigin
        // WKSecurityOrigin reports the default port as 0; normalize both sides.
        let topScheme = top.scheme?.lowercased() ?? ""
        let topHost = top.host?.lowercased() ?? ""
        let topPort = top.port ?? 0
        return origin.protocol.lowercased() == topScheme
            && origin.host.lowercased() == topHost
            && origin.port == topPort
    }

    /// Whether the frame's origin is a secure context. Secure schemes qualify
    /// outright; plaintext http only on loopback hosts.
    static func isSecureContext(_ frame: WKFrameInfo) -> Bool {
        let origin = frame.securityOrigin
        let scheme = origin.protocol.lowercased()
        if ["https", "file", "deepscape"].contains(scheme) { return true }
        if scheme == "http" {
            let host = origin.host.lowercased()
            return host == "localhost" || host.hasSuffix(".localhost")
                || host == "127.0.0.1" || host == "::1"
        }
        return false
    }

    /// The canonical origin key for a frame, used as the per-origin permission key. For a
    /// normal host it is host + `:port` when non-default — matching JS `location.host`
    /// (`example.com`, `localhost:12345`). A `file:` page has no host, so it is keyed by its
    /// full path (`file:///Users/…/page.html`) — each file is its own origin. Other hostless
    /// schemes fall back to their scheme. Consent is only offered on secure contexts, so a
    /// host origin doesn't fold in its scheme.
    static func originKey(_ frame: WKFrameInfo) -> String {
        let origin = frame.securityOrigin
        let host = origin.host.lowercased()
        if !host.isEmpty {
            return origin.port != 0 ? "\(host):\(origin.port)" : host
        }
        // Hostless origin (file:, data:, …): derive from the frame's own URL.
        if let url = frame.request.url {
            if url.isFileURL { return "file://\(url.path)" }
            if let scheme = url.scheme?.lowercased() { return "\(scheme)://" }
        }
        return "unknown"
    }

    /// A human-readable subject for consent copy, and its sentence-start capitalization.
    /// A host shows quoted (`“example.com”`); a `file:` page shows "this file" (browsers do
    /// the same, since a path is noisy and every local file shares the look); anything else
    /// "this page".
    static func originDisplay(_ frame: WKFrameInfo) -> (subject: String, capitalized: String) {
        let origin = frame.securityOrigin
        let host = origin.host.lowercased()
        if !host.isEmpty {
            let h = origin.port != 0 ? "\(host):\(origin.port)" : host
            let quoted = "\u{201C}\(h)\u{201D}"
            return (quoted, quoted)
        }
        if let url = frame.request.url, url.isFileURL {
            return ("this file", "This file")
        }
        return ("this page", "This page")
    }
}
