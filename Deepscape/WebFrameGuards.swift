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

    /// The canonical origin key for a frame: host, plus `:port` only when non-default —
    /// matching what JS `location.host` reports (`example.com`, `localhost:12345`). Used
    /// as the per-origin permission key. Consent is only ever offered on secure contexts,
    /// so scheme is not folded in.
    static func originKey(_ frame: WKFrameInfo) -> String {
        let origin = frame.securityOrigin
        let host = origin.host.lowercased()
        // WKSecurityOrigin reports the default port as 0.
        return origin.port != 0 ? "\(host):\(origin.port)" : host
    }
}
