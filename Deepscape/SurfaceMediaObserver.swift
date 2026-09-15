//
//  SurfaceMediaObserver.swift
//  Deepscape
//
//  Watches one web view's live media activity and publishes it into `SurfaceMediaStateStore`
//  keyed by the surface's id: microphone capture, camera capture, and audio playback. Every
//  other view of that activity — the tab icons, the ancestor group tabs, and the display-sleep
//  assertion — is derived from the store, so this observer is the single writer and never talks
//  to any of them directly.
//
//  Sources:
//    - `microphoneCaptureState` / `cameraCaptureState` — public, Swift key-path KVO.
//    - `_isPlayingAudio` — WebKit private SPI (verified KVO-observable); string KVO because it
//      has no Swift key path. This is the broad "the tab is making sound" signal a WebKit-based
//      browser uses for its audible-tab indicator.
//
//  Applies to any WKWebView-backed surface — browser tabs and plugin/app surfaces alike.
//  Released on `invalidate()` (surface teardown) and, as a backstop, on `deinit`.
//

import WebKit

final class SurfaceMediaObserver: NSObject {
    private let surfaceID: UUID
    private weak var webView: WKWebView?
    private var micObservation: NSKeyValueObservation?
    private var cameraObservation: NSKeyValueObservation?
    private var audioObserving = false

    init(webView: WKWebView, surfaceID: UUID) {
        self.surfaceID = surfaceID
        self.webView = webView
        super.init()
        // `.initial` seeds the current value so a surface that is already active when observed
        // (e.g. a restored/adopted one) is accounted for immediately.
        micObservation = webView.observe(\.microphoneCaptureState, options: [.initial, .new]) { [weak self] _, _ in
            self?.publish()
        }
        cameraObservation = webView.observe(\.cameraCaptureState, options: [.initial, .new]) { [weak self] _, _ in
            self?.publish()
        }
        webView.addObserver(self, forKeyPath: "_isPlayingAudio", options: [.initial, .new], context: nil)
        audioObserving = true
    }

    override func observeValue(forKeyPath keyPath: String?, of object: Any?,
                               change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?) {
        if keyPath == "_isPlayingAudio" { publish() }
    }

    private func publish() {
        guard let webView else { return }
        let state = SurfaceMediaState(
            microphone: webView.microphoneCaptureState != .none,
            camera: webView.cameraCaptureState != .none,
            playingAudio: (webView.value(forKey: "_isPlayingAudio") as? Bool) ?? false
        )
        SurfaceMediaStateStore.shared.set(state, surfaceID: surfaceID)
    }

    /// Stop observing and drop this surface's entry. Idempotent.
    func invalidate() {
        micObservation = nil
        cameraObservation = nil
        if audioObserving, let webView {
            webView.removeObserver(self, forKeyPath: "_isPlayingAudio")
            audioObserving = false
        }
        SurfaceMediaStateStore.shared.clear(surfaceID: surfaceID)
    }

    deinit { invalidate() }
}
