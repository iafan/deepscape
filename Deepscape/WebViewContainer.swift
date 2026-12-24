//
//  WebViewContainer.swift
//  Deepscape
//
//  Created by Igor Afanasyev on 2/14/26.
//

import AppKit
import SwiftUI
import WebKit

/// An NSView container that isolates WKWebView layout from SwiftUI's hosting view.
///
/// When a WKWebView is embedded via NSViewRepresentable, live window resizing
/// causes a reentrant layout cycle: the hosting view lays out SwiftUI content,
/// which lays out the WKWebView, which invalidates layout back up to the hosting
/// view — producing the warning:
///   "NSHostingView is being laid out reentrantly while rendering its SwiftUI content"
///
/// This container breaks the cycle by:
/// - Reporting no intrinsic content size, so the web view never requests size
///   changes that propagate up to SwiftUI.
/// - Overriding `layout()` to set the child frame directly without calling super,
///   avoiding layout invalidation back up to the hosting view.
/// - Using `.onSetNeedsDisplay` redraw policy to prevent synchronous layer redraws
///   during live resize from triggering additional layout passes.
class WebViewContainer: NSView {
    private var errorOverlay: NSView?
    /// The "still connecting" cover over a stalled load with no page committed beneath it.
    private var stallOverlay: NSView?
    private var authOverlay: NSView?
    private var _blockingOverlay: PaneBlockingOverlay?
    /// This pane's blocking overlay: shows a modal SwiftUI overlay over the web view and blocks its
    /// events while up (`blockingOverlay.present { … }` / `.dismiss()`; see
    /// WebView+BlockingOverlay.swift). Created on first use so panes that never raise one pay
    /// nothing; it cleans up its own window when this container is released. The lifecycle hooks
    /// poke `_blockingOverlay?.sync()` directly so they don't force it into existence.
    var blockingOverlay: PaneBlockingOverlay {
        if let _blockingOverlay { return _blockingOverlay }
        let overlay = PaneBlockingOverlay(host: self)
        _blockingOverlay = overlay
        return overlay
    }
    /// The pane's status bar (bottom-left), fed by the coordinator's status slot (link hover,
    /// and any future producer via `setStatus(_:from:)`). It floats over the web view without
    /// hiding it, so it stays out of `syncWebViewVisibility`.
    private lazy var statusBubble = PaneStatusBubble(host: self)
    /// True while a retry (Reload from an error) is in flight: the web view stays
    /// hidden — even though the error overlay is gone — until the navigation
    /// commits, so the stale page doesn't flash before a repeated failure.
    private var awaitingCommit = false

    var coordinator: WebView.Coordinator? {
        didSet {
            coordinator?.onNavigationErrorChanged = { [weak self] in
                self?.updateErrorOverlay()
            }
            coordinator?.onAuthChallengeChanged = { [weak self] in
                self?.updateAuthOverlay()
            }
            coordinator?.onNavigationCommitted = { [weak self] in
                guard let self, self.awaitingCommit else { return }
                self.awaitingCommit = false
                self.syncWebViewVisibility()
            }
            // A retry started (from the overlay's Reload or the URL bar's): keep the web view
            // hidden until it commits, so clearing the error doesn't flash the stale page.
            coordinator?.onRetryStarted = { [weak self] in
                self?.awaitingCommit = true
            }
            coordinator?.onLoadStallChanged = { [weak self] in
                self?.updateStallNotice()
            }
            coordinator?.onStatusChanged = { [weak self] in
                guard let self else { return }
                self.statusBubble.show(self.coordinator?.statusMessage)
            }
        }
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric)
    }

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        for subview in subviews {
            subview.frame = bounds
        }
        // Keep any blocking overlay glued to this pane as it resizes (window resize, split
        // drag).
        _blockingOverlay?.sync()
        statusBubble.layout()
    }

    // A WKWebView reparented into another pane/window can keep showing a blank or stale frame
    // until the window's occlusion state next changes (e.g. it resigns key) — its content is
    // composited from a separate process whose layer isn't re-attached on the move. Forcing a
    // frame change recomposites it, the same way a manual window resize does.
    //
    // `viewDidMoveToWindow` alone misses the *same-window* move (dragging a tab into a sister
    // pane): `addSubview` reparents the view directly between two containers in the same
    // window, so `window` never transitions and that callback never fires. `viewDidMoveToSuperview`
    // fires on every reparent (window change or not), so it's the reliable trigger; we keep the
    // window hook too for the cross-window ordering where the view enters a window only later.
    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        scheduleReparentRepaint()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        scheduleReparentRepaint()
        // This pane's surface is shared and moves between windows/panes: when it leaves the
        // window (its tab is unselected) hide any blocking overlay; when it re-enters,
        // re-parent it to the new window and show it. That also defers a background tab's dialog
        // until the tab is shown, matching how a browser handles a background-tab dialog.
        _blockingOverlay?.sync()
    }

    private func scheduleReparentRepaint() {
        guard window != nil, coordinator?.wkWebView != nil else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.window != nil, let webView = self.coordinator?.wkWebView else { return }
            let bounds = self.bounds
            webView.frame = bounds.insetBy(dx: 0, dy: bounds.height > 1 ? 1 : 0)
            DispatchQueue.main.async { [weak self] in
                guard let self, let webView = self.coordinator?.wkWebView else { return }
                webView.frame = self.bounds
            }
        }
    }

    // MARK: - Error Overlay

    private var colorScheme: ColorScheme {
        effectiveAppearance.colorScheme
    }

    /// The web view is hidden whenever a full-cover overlay is showing. The stall cover is the
    /// exception: it sits over a blank tab, and the web view stays unhidden beneath it so it
    /// keeps keyboard focus — Esc there stops the load (`DeepscapeWebView.keyDown`).
    private func syncWebViewVisibility() {
        coordinator?.wkWebView?.isHidden = errorOverlay != nil || authOverlay != nil || awaitingCommit
    }

    /// A full-pane `PlaceholderMessage` cover, added on top of the web view.
    private func addMessageCover(systemImage: String, text: String, detail: String?,
                                 buttons: [PlaceholderButton]) -> NSView {
        let theme = ThemeContext(scheme: colorScheme)
        let hosting = NSHostingView(rootView:
            PlaceholderPanel(bgColor: theme.bg) {
                PlaceholderMessage(
                    systemImage: systemImage,
                    text: text,
                    detail: detail,
                    buttons: buttons,
                    fgColor: theme.fg
                )
            }
        )
        addSubview(hosting)
        hosting.frame = bounds
        return hosting
    }

    func showError(message: String, detail: String?, buttons: [PlaceholderButton] = []) {
        errorOverlay?.removeFromSuperview()
        errorOverlay = addMessageCover(systemImage: "exclamationmark.triangle", text: message,
                                       detail: detail, buttons: buttons)
        syncWebViewVisibility()
    }

    func hideError() {
        errorOverlay?.removeFromSuperview()
        errorOverlay = nil
        syncWebViewVisibility()
    }

    private func updateErrorOverlay() {
        guard let error = coordinator?.navigationError else {
            hideError()
            return
        }

        // The overlay now governs visibility; drop any pending retry gate so a
        // later Go Back reveals the web view correctly.
        awaitingCommit = false

        var buttons: [PlaceholderButton] = []

        switch error.recovery {
        case .acceptCertificate:
            // An invalid certificate fails the same way on every retry, so Reload is replaced by
            // trusting it and retrying (see Coordinator.acceptCertificateAndRetry).
            buttons.append(PlaceholderButton(title: "Continue Anyway") { [weak self] in
                self?.coordinator?.acceptCertificateAndRetry()
            })
        case .allowFileAccess:
            // The sandbox refuses a retry too; only a wider folder for the page gets past it.
            buttons.append(PlaceholderButton(title: "Allow Access\u{2026}") { [weak self] in
                self?.coordinator?.requestFileAccess()
            })
        case .unavailable:
            break
        case .retry:
            // Reload retries the failing URL directly (see Coordinator.reload), which clears the
            // error and, on success, dismisses this overlay. reload() raises onRetryStarted, which
            // keeps the web view hidden through the retry so the stale page doesn't flash.
            buttons.append(PlaceholderButton(title: "Reload", isDefault: true) { [weak self] in
                self?.coordinator?.reload()
            })
        }

        // "Go Back" here shares the URL bar's back semantics (see Coordinator.navigateBack):
        // a provisional failure never committed, so back dismisses the error to reveal the page
        // still shown beneath it; a committed failure navigated away, so back is history back.
        if coordinator?.canNavigateBack == true {
            buttons.append(PlaceholderButton(title: "Go Back") { [weak self] in
                self?.coordinator?.navigateBack()
            })
        }

        showError(message: error.message, detail: error.detail, buttons: buttons)
    }

    // MARK: - Stall Notice

    /// Call out a load that has waited `loadStallDelay` with no response, offering retry and
    /// stop — otherwise a hung load looks like an empty page until the 60 s request timeout.
    /// Over a blank tab (nothing committed) it's a cover with buttons; over a page that's still
    /// showing, a status-bar line, so the page stays usable while the new one is awaited.
    private func updateStallNotice() {
        stallOverlay?.removeFromSuperview()
        stallOverlay = nil
        guard let coordinator, coordinator.isLoadStalled else {
            coordinator?.setStatus(nil, from: .loadStall)
            syncWebViewVisibility()
            return
        }
        let host = coordinator.retryURL?.host() ?? "the server"
        if coordinator.committedURL == nil {
            stallOverlay = addMessageCover(
                systemImage: "hourglass",
                text: "Still connecting…",
                detail: host,
                buttons: [
                    PlaceholderButton(title: "Retry", isDefault: true) { [weak self] in
                        self?.coordinator?.reload()
                    },
                    PlaceholderButton(title: "Stop") { [weak self] in self?.coordinator?.stopLoading() },
                ]
            )
        } else {
            coordinator.setStatus("Still connecting to \(host)… ⌘R retries, Esc stops", from: .loadStall)
        }
        syncWebViewVisibility()
    }

    // MARK: - Auth Overlay

    private func updateAuthOverlay() {
        authOverlay?.removeFromSuperview()
        authOverlay = nil

        guard let challenge = coordinator?.authChallenge else {
            syncWebViewVisibility()
            return
        }

        let theme = ThemeContext(scheme: colorScheme)
        let hosting = NSHostingView(rootView:
            PlaceholderPanel(bgColor: theme.bg) {
                AuthChallengeView(
                    host: challenge.host,
                    realm: challenge.realm,
                    failed: challenge.failed,
                    fgColor: theme.fg,
                    onSubmit: { username, password in
                        challenge.submit(username: username, password: password)
                    },
                    onCancel: {
                        challenge.cancel()
                    }
                )
            }
        )
        addSubview(hosting)
        hosting.frame = bounds
        authOverlay = hosting
        syncWebViewVisibility()

        // Give the hosting view's text field first responder so typing starts immediately.
        window?.makeFirstResponder(hosting)
    }

    // MARK: - JavaScript Dialog

    /// Present a page-originated dialog (window.alert / confirm / prompt) as a pane-scoped modal:
    /// a dimmed scrim with a MessageSheet card near the top of the pane, via this pane's blocking
    /// overlay. The caller builds the MessageSheet with callbacks that resolve WebKit's completion
    /// handler and dismiss. Passes down this pane's own corner rounding so the overlay's dim
    /// matches it.
    func presentJavaScriptDialog(_ sheet: MessageSheet) {
        // Let the host ring this pane's tab when it isn't the one in view (a background tab or a
        // backgrounded window) — the overlay itself is deferred until the tab is shown, so the
        // ring is the only cue that a dialog is waiting.
        coordinator?.onJavaScriptDialogPresented?()
        blockingOverlay.present(cornerRadii: paneCornerRadii,
                                layout: { overlay, card in
                                    // Centered horizontally, a constant gap below the pane's top.
                                    CGPoint(x: (overlay.width - card.width) / 2, y: 40)
                                },
                                animation: sheetPaneOverlayAnimation) {
            JavaScriptDialogCard(theme: ThemeContext(scheme: colorScheme)) { sheet }
        }
    }

    /// This pane's surface corner rounding, matching `RoundedPaneClip` in PaneTreeView — uniform
    /// on all four corners, zero when the `roundedPaneCorners` setting is off.
    private var paneCornerRadii: RectangleCornerRadii {
        let r = AppSettings.shared.roundedPaneCorners.boolValue ? PaneView.paneCornerRadius : 0
        return RectangleCornerRadii(topLeading: r, bottomLeading: r, bottomTrailing: r, topTrailing: r)
    }

    func dismissJavaScriptDialog() {
        _blockingOverlay?.dismiss()
        // Return keyboard focus to this surface (in place, no window raise): that makes its tab
        // the active one, which is what clears the pending-dialog highlight.
        coordinator?.onJavaScriptDialogDismissed?()
    }
}

