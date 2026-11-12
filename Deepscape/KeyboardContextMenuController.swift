//
//  KeyboardContextMenuController.swift
//  Deepscape
//

import WebKit

/// One web view's side of `KeyboardContextMenu`: learns its frames (their `register` messages)
/// and opens the page's context menu from the keyboard.
final class KeyboardContextMenuController: NSObject, WKScriptMessageHandler {
    /// The web view. Weak — the coordinator owns both.
    var webView: WKWebView? {
        get { registry.webView }
        set { registry.webView = newValue }
    }

    private let registry = FrameRegistry(world: KeyboardContextMenu.world)

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.body as? String == "register" else { return }
        registry.register(message.frameInfo)
    }

    /// Forget every frame — on main-frame navigation, whose new document tree makes the old
    /// handles stale (mirrors `ThemeStylesheetController.clearFrames`).
    func clearFrames() {
        registry.clear()
    }

    /// Open WebKit's context menu where the pointer is, or at the page's center. The click is
    /// placed now, while the pointer is where the user pressed the key, and sent once every
    /// frame is armed; frames that are gone are dropped along the way.
    func open() {
        guard let webView, let event = webView.keyboardRightClick() else { return }
        registry.evalAll("window.__dsArmContextMenu && window.__dsArmContextMenu()") { [weak webView] in
            webView?.rightMouseDown(with: event)
        }
    }
}
