//
//  TrackingURLUnwrapper.swift
//  Deepscape
//
//  Turns a link-wrapper URL into the real destination it wraps. Sites route outbound links
//  through a redirector that carries the true target in a query parameter (Google's
//  https://www.google.com/url?q=<dest> in Search, Calendar, Docs, …); following it costs an
//  extra hop and leaks a click to the redirector. When "Unwrap tracking URLs" is on, a
//  recognized wrapper is replaced by its embedded destination before it is ever navigated to.
//
//  Applied at the navigation entry points: `WebView.Coordinator.decidePolicyFor` for in-frame
//  loads, and `WindowController.openURL`/`openURLInNewTab` for links opened as a new tab — the
//  latter so an unwrapped destination is what silent-redirect probing sees (see
//  `SilentRedirectProber`), e.g. a Google-wrapped Zoom link becomes the Zoom URL and can hand
//  off to the app.
//
//  Rules are additive; Google's `/url?q=` is the first.
//

import Foundation

enum TrackingURLUnwrapper {

    /// The real destination wrapped inside `url`, or nil when it is not a recognized wrapper
    /// (or the feature is off). Idempotent — an already-unwrapped URL returns nil — so callers
    /// can re-run it on the result without looping.
    static func unwrap(_ url: URL) -> URL? {
        guard AppSettings.shared.unwrapTrackingURLs.boolValue else { return nil }
        return unwrapGoogleRedirect(url)
    }

    /// Google's outbound-link wrapper: `https://www.google.com/url?q=<percent-encoded dest>&…`.
    /// The destination is the `q` parameter (URLComponents percent-decodes it), kept only when
    /// it is itself an http(s) URL — so a `q` that isn't a web link is left alone.
    private static func unwrapGoogleRedirect(_ url: URL) -> URL? {
        guard let host = url.host?.lowercased(),
              host == "google.com" || host.hasSuffix(".google.com"),
              url.path == "/url",
              let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let q = comps.queryItems?.first(where: { $0.name == "q" })?.value,
              let dest = URL(string: q),
              let scheme = dest.scheme?.lowercased(), scheme == "http" || scheme == "https"
        else { return nil }
        return dest
    }
}
