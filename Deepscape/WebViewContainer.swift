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
    private var authOverlay: NSView?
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
        effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .dark : .light
    }

    /// The web view is hidden whenever a full-cover overlay is showing.
    private func syncWebViewVisibility() {
        coordinator?.wkWebView?.isHidden = errorOverlay != nil || authOverlay != nil || awaitingCommit
    }

    func showError(message: String, detail: String?, buttons: [PlaceholderButton] = []) {
        errorOverlay?.removeFromSuperview()
        let colorScheme = self.colorScheme
        let hosting = NSHostingView(rootView:
            PlaceholderPanel(bgColor: AppSettings.shared.themeColor("colors.bg", for: colorScheme)) {
                PlaceholderMessage(
                    systemImage: "exclamationmark.triangle",
                    text: message,
                    detail: detail,
                    buttons: buttons,
                    fgColor: AppSettings.shared.themeColor("colors.fg", for: colorScheme)
                )
            }
        )
        addSubview(hosting)
        hosting.frame = bounds
        errorOverlay = hosting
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

        let webView = coordinator?.wkWebView

        var buttons: [PlaceholderButton] = []

        // Reload retries the failing URL directly (see Coordinator.reload), which
        // clears the error and, on success, dismisses this overlay. Keep the web
        // view hidden through the retry until the navigation commits, so the stale
        // page doesn't flash before a repeated failure.
        buttons.append(PlaceholderButton(title: "Reload") { [weak self] in
            guard let self else { return }
            self.awaitingCommit = true
            self.coordinator?.reload()
        })

        // Provisional failure: navigation failed before committing, previous page is still loaded.
        // Committed failure: webview navigated away, need goBack() to return.
        let showGoBack = error.isProvisional ? (webView?.url != nil) : (webView?.canGoBack == true)
        if showGoBack {
            buttons.append(PlaceholderButton(title: "Go Back") { [weak self] in
                if !error.isProvisional {
                    webView?.goBack()
                }
                self?.coordinator?.navigationError = nil
            })
        }

        showError(message: error.message, detail: error.detail, buttons: buttons)
    }

    // MARK: - Auth Overlay

    private func updateAuthOverlay() {
        authOverlay?.removeFromSuperview()
        authOverlay = nil

        guard let challenge = coordinator?.authChallenge else {
            syncWebViewVisibility()
            return
        }

        let colorScheme = self.colorScheme
        let hosting = NSHostingView(rootView:
            PlaceholderPanel(bgColor: AppSettings.shared.themeColor("colors.bg", for: colorScheme)) {
                AuthChallengeView(
                    host: challenge.host,
                    realm: challenge.realm,
                    failed: challenge.failed,
                    fgColor: AppSettings.shared.themeColor("colors.fg", for: colorScheme),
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
}

