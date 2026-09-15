//
//  MediaWakeBridge.swift
//  Deepscape
//
//  Keeps the screen awake for a tab that is actively playing audible video (YouTube, Netflix,
//  …), the way a browser does. An injected script reports when such playback starts and stops,
//  and this bridge maps that to one reference-counted reason on `SleepInhibitor`.
//
//  Video calls are handled separately by `CaptureSleepObserver` (mic/camera capture state), and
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
        source: jsSource,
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

// MARK: - Injected JS

private let jsSource = """
(function() {
    var mh = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.mediaWake;
    if (!mh) return;
    // Report on/off, coalesced so we only post on a transition.
    var last = false;
    function report(active) {
        if (last === active) return;
        last = active;
        try { mh.postMessage({ kind: 'video', active: active }); } catch (e) {}
    }

    // Keep the screen awake for a visible tab actually playing unmuted video (YouTube, Netflix,
    // …), the way a browser does. Muted/background hero videos are excluded.
    var playing = new Set();
    function counts(el) {
        return el instanceof HTMLVideoElement && !el.paused && !el.ended
            && !el.muted && el.readyState >= 2
            && (el.videoWidth > 0 || !!el.srcObject);
    }
    function reeval(el) {
        if (counts(el)) playing.add(el); else playing.delete(el);
        report(playing.size > 0);
    }
    // Media events don't bubble, so listen in the capture phase at the document.
    ['playing', 'play', 'pause', 'ended', 'emptied', 'volumechange', 'loadedmetadata'].forEach(function(ev) {
        document.addEventListener(ev, function(e) {
            if (e.target instanceof HTMLVideoElement) reeval(e.target);
        }, true);
    });
    // A hidden tab's video isn't keeping the visible screen awake.
    document.addEventListener('visibilitychange', function() {
        if (document.visibilityState === 'hidden') { playing.clear(); report(false); }
    });
})();
"""
