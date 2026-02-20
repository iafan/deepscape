//
//  TabContentContainerView.swift
//  Deepscape
//

import SwiftUI
import WebKit

/// NSViewRepresentable that hosts a single child NSView from TabViewStore.
/// On each SwiftUI update it swaps the visible child to match the selected tab.
struct TabContentContainerView: NSViewRepresentable {
    var store: TabViewStore
    var selectedTab: Tab?
    var projectDir: String?

    func makeNSView(context: Context) -> TabContentContainer {
        TabContentContainer()
    }

    func updateNSView(_ container: TabContentContainer, context: Context) {
        container.subviews.forEach { $0.removeFromSuperview() }
        guard let tab = selectedTab else { return }
        let child = store.view(for: tab, projectDir: projectDir)
        container.addSubview(child)
        child.frame = container.bounds
        child.autoresizingMask = [.width, .height]

        // Update navigation callbacks for browser tabs
        if let coordinator = store.coordinator(for: tab.id) {
            coordinator.onNavigationError = store.onNavigationError
            coordinator.onNavigationSuccess = store.onNavigationSuccess
        }

        // Focus the child view on tab switch (not on every SwiftUI redraw)
        if container.currentTabID != tab.id {
            container.currentTabID = tab.id
            DispatchQueue.main.async {
                if let terminal = child as? GhosttyTerminalContainer {
                    container.window?.makeFirstResponder(terminal)
                } else if let webView = child.subviews.first(where: { $0 is WKWebView }) {
                    container.window?.makeFirstResponder(webView)
                }
            }
        }
    }
}

/// Container NSView that breaks the SwiftUI reentrant layout cycle,
/// identical in purpose to WebViewContainer.
class TabContentContainer: NSView {
    var currentTabID: UUID?

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric)
    }

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        subviews.first?.frame = bounds
    }
}
