//
//  MediaWakeBridge.swift
//  Deepscape
//
//  Keeps the screen awake for a tab that is actively playing audible video (YouTube, Netflix,
//  …), the way a browser does. An injected script reports when such playback starts and stops,
//  and this bridge maps that to one reference-counted reason on `SleepInhibitor`.
//
//  Video calls are handled separately by `SurfaceMediaObserver` (mic/camera capture state), and
//  the Screen Wake Lock API is handled natively by WebKit — this bridge covers only the plain
//  video-playback case, which neither of those does.
//
//  It owns no policy: it relays `{ kind, active }` messages to the inhibitor, keyed by its own
//  identity so one tab's reason is independent of another's, and releases it on teardown
//  (`releaseAll`, plus a `deinit` backstop) so a closed tab can't strand the assertion.
//

import WebKit

final class MediaWakeBridge: NSObject, WKScriptMessageHandler {
    /// Stable per-bridge owner id for `SleepInhibitor` keys, so this tab's reasons are scoped
    /// to it and cleared together on teardown.
    private let owner = UUID().uuidString

    static let userScript = WKUserScript(
        source: JSPreprocessor.loadScript("media-wake"),
        injectionTime: .atDocumentStart,
        forMainFrameOnly: false
    )

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any],
              let kind = body["kind"] as? String,
              let active = body["active"] as? Bool,
              kind == "video" else { return }
        SleepInhibitor.shared.set(active, key: "\(owner):\(kind)")
    }

    /// Release every reason this tab holds — called when its view is torn down.
    func releaseAll() {
        SleepInhibitor.shared.clearAll(owner: owner)
    }

    deinit { releaseAll() }
}
