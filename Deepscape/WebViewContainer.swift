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

    var coordinator: WebView.Coordinator? {
        didSet {
            coordinator?.onNavigationErrorChanged = { [weak self] in
                self?.updateErrorOverlay()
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

    // MARK: - Error Overlay

    func showError(message: String, detail: String?, buttons: [PlaceholderButton] = []) {
        errorOverlay?.removeFromSuperview()
        coordinator?.wkWebView?.isHidden = true
        let colorScheme: ColorScheme = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .dark : .light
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
    }

    func hideError() {
        errorOverlay?.removeFromSuperview()
        errorOverlay = nil
        coordinator?.wkWebView?.isHidden = false
    }

    private func updateErrorOverlay() {
        guard let error = coordinator?.navigationError else {
            hideError()
            return
        }

        let webView = coordinator?.wkWebView

        var buttons: [PlaceholderButton] = []

        // Reload retries the failing URL directly (see Coordinator.reload), which
        // clears the error and, on success, dismisses this overlay.
        buttons.append(PlaceholderButton(title: "Reload") { [weak self] in
            self?.coordinator?.reload()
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
}

