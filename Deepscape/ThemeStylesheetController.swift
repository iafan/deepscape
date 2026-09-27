//
//  ThemeStylesheetController.swift
//  Deepscape
//

import WebKit

/// One web view's side of `ThemeStylesheet`: learns which of its frames link theme.css (their
/// `register` messages) and, on `.themeStylesheetChanged`, has each re-fetch it.
final class ThemeStylesheetController: NSObject, WKScriptMessageHandler {
    /// The web view. Weak — the coordinator owns both.
    var webView: WKWebView? {
        get { registry.webView }
        set { registry.webView = newValue }
    }

    private let registry = FrameRegistry(world: ThemeStylesheet.world)
    private var observer: NSObjectProtocol?

    override init() {
        super.init()
        observer = NotificationCenter.default.addObserver(
            forName: .themeStylesheetChanged, object: nil, queue: .main
        ) { [weak self] note in
            guard let version = note.object as? Int else { return }
            self?.refresh(version)
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.body as? String == "register" else { return }
        registry.register(message.frameInfo)
    }

    /// Forget every frame — on main-frame navigation, whose new document tree makes the old
    /// handles stale (mirrors `HintNavigationController.clearFrames`).
    func clearFrames() {
        registry.clear()
    }

    /// Has every registered frame re-fetch theme.css, dropping subframes that are gone.
    private func refresh(_ version: Int) {
        let targets = registry.frames
        guard !targets.isEmpty else { return }
        var live: [WKFrameInfo] = []
        let group = DispatchGroup()
        for frame in targets {
            group.enter()
            registry.eval("window.__dsThemeRefresh && window.__dsThemeRefresh(\(version))", in: frame) { _, ok in
                if ok, let frame { live.append(frame) }
                group.leave()
            }
        }
        group.notify(queue: .main) { [weak self] in self?.registry.keepSubframes(live) }
    }
}
