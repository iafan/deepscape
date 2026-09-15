//
//  CaptureSleepObserver.swift
//  Deepscape
//
//  Keeps the screen awake for the whole of a video call. A page's own `navigator.wakeLock`
//  (WebKit grants it natively) is released the moment its tab stops being visible, so switching
//  tabs or apps mid-call lets the screensaver in. Instead we keep the display awake while the
//  microphone or camera is actually capturing — for the entire call, regardless of which tab is
//  frontmost.
//
//  It observes a web view's public `microphoneCaptureState` / `cameraCaptureState` (KVO) and
//  holds one reference-counted reason on `SleepInhibitor` while either is live (`.active` or
//  `.muted` — a muted mic is still an in-progress call). Released on `invalidate()` (tab
//  teardown) and, as a backstop, on `deinit`.
//

import WebKit

final class CaptureSleepObserver {
    private let key: String
    private var micObservation: NSKeyValueObservation?
    private var cameraObservation: NSKeyValueObservation?

    init(webView: WKWebView, owner: String) {
        key = "\(owner):capture"
        // `.initial` seeds the current value so a web view that is already capturing (e.g. a
        // restored/adopted surface) is accounted for immediately.
        micObservation = webView.observe(\.microphoneCaptureState, options: [.initial, .new]) { [weak self] wv, _ in
            self?.update(wv)
        }
        cameraObservation = webView.observe(\.cameraCaptureState, options: [.initial, .new]) { [weak self] wv, _ in
            self?.update(wv)
        }
    }

    private func update(_ webView: WKWebView) {
        let capturing = webView.microphoneCaptureState != .none || webView.cameraCaptureState != .none
        SleepInhibitor.shared.set(capturing, key: key)
    }

    /// Stop observing and drop the reason. Idempotent.
    func invalidate() {
        micObservation = nil
        cameraObservation = nil
        SleepInhibitor.shared.set(false, key: key)
    }

    deinit { invalidate() }
}
