//
//  WebHostView.swift
//  Deepscape
//
//  A web-backed tab's registered surface view (browser or app): its page — the
//  `WebViewContainer` holding the web view — as content, or, while the tab waits to be opened
//  (auto-open off, or suspended), its "click to open" card. The host outlives the page: a
//  suspend or recycle tears the page down and a wake or recycle builds a new one inside the
//  same host (`TabViewStore.syncWebHost`), so the surface's registered view never changes. It also
//  holds the tab's dialogs, which can show over either.
//

import AppKit
import SwiftUI
import WebKit

final class WebHostView: SurfaceHostView {
    private(set) lazy var dialogs = PaneDialogs(host: self)

    /// A host already holding a live page — one built outside the tab path (a popup, a probed
    /// link promoted to a tab).
    convenience init(page: NSView) {
        self.init()
        setContent(page)
    }

    override func layout() {
        super.layout()
        dialogs.sync()
    }

    // An unselected tab's view is out of the window; its dialog waits until the tab is shown.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        dialogs.sync()
    }

    /// The page takes keyboard focus through its web view, not its container.
    override var contentFocusTarget: NSView? {
        content?.subviews.first(where: { $0 is WKWebView })
    }

    /// Show (or refresh) the open card: `text` — the URL the tab would load, or an app tab's
    /// title — captioned with `note` (why it's suspended), if any.
    func showOpenCard(text: String, note: String?, onOpen: @escaping () -> Void) {
        showCard(onActivate: onOpen) { theme, activate in
            AnyView(OpenCard(text: text, note: note, font: ThemeFont.regular(),
                             bgColor: theme.bg, fgColor: theme.fg, onOpen: activate))
        }
    }
}
