//
//  FrameRegistry.swift
//  Deepscape
//
//  The frames of one web view that a native controller drives through an injected script.
//  WebKit has no API to enumerate a web view's frames, so each frame's script posts `register`
//  and the controller hands the message's `WKFrameInfo` here; the controller then addresses the
//  frames with `evaluateJavaScript(in: frame, in: world)`, in the script's isolated world. Shared
//  by `HintNavigationController` and `ThemeStylesheetController`.
//

import WebKit

final class FrameRegistry {
    /// The web view whose frames these are. Weak — the coordinator owns both.
    weak var webView: WKWebView?
    /// The content world the frames' script runs in, and so every eval must target.
    private let world: WKContentWorld

    /// Whether the main frame registered. It's addressed with `nil`, so needs no stored handle.
    private(set) var mainFrameRegistered = false
    /// Registered subframes. A handle goes stale when its frame navigates away; the owner drops
    /// it (`keepSubframes`) once an eval to it fails.
    private(set) var subframes: [WKFrameInfo] = []

    init(world: WKContentWorld) {
        self.world = world
    }

    /// The registered frames, main frame first (`nil`).
    var frames: [WKFrameInfo?] { (mainFrameRegistered ? [nil] : []) + subframes.map { $0 } }

    /// Record the frame a `register` message came from.
    func register(_ frame: WKFrameInfo) {
        if frame.isMainFrame { mainFrameRegistered = true } else { subframes.append(frame) }
    }

    /// Forget every frame — on main-frame navigation, whose new document tree makes the old
    /// handles stale.
    func clear() {
        mainFrameRegistered = false
        subframes.removeAll()
    }

    /// Keep only `live` of the registered subframes (compared by identity).
    func keepSubframes(_ live: [WKFrameInfo]) {
        subframes = subframes.filter { frame in live.contains { $0 === frame } }
    }

    /// Run `js` in `frame` (`nil` = main frame), in the registry's world. The completion gets
    /// the result and whether the frame could be reached.
    func eval(_ js: String, in frame: WKFrameInfo?, _ completion: ((Any?, Bool) -> Void)? = nil) {
        guard let webView else { completion?(nil, false); return }
        webView.evaluateJavaScript(js, in: frame, in: world) { result in
            switch result {
            case .success(let value): completion?(value, true)
            case .failure: completion?(nil, false)
            }
        }
    }

    /// Run `js` in every registered frame, then drop the subframes it couldn't reach (navigated
    /// away). `completion` runs on the main queue once every frame has answered. Used where every
    /// frame gets the same call and only reachability matters; `HintNavigationController` sweeps
    /// frames itself, as it reads each frame's result.
    func evalAll(_ js: String, completion: (() -> Void)? = nil) {
        var live: [WKFrameInfo] = []
        let group = DispatchGroup()
        for frame in frames {
            group.enter()
            eval(js, in: frame) { _, ok in
                if ok, let frame { live.append(frame) }
                group.leave()
            }
        }
        group.notify(queue: .main) { [weak self] in
            self?.keepSubframes(live)
            completion?()
        }
    }
}
