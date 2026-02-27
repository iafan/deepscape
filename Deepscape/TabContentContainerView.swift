//
//  TabContentContainerView.swift
//  Deepscape
//

import SwiftUI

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
        guard let tab = selectedTab else {
            container.subviews.forEach { $0.removeFromSuperview() }
            return
        }
        let child = store.view(for: tab, projectDir: projectDir)
        if container.subviews.first !== child {
            container.subviews.forEach { $0.removeFromSuperview() }
            container.addSubview(child)
            child.frame = container.bounds
            child.autoresizingMask = [.width, .height]
            // Reset so focus logic re-triggers (e.g. app type changed from .new to .terminal)
            container.currentTabID = nil
        }

        // Update navigation callbacks for browser tabs
        if let coordinator = store.coordinator(for: tab.id) {
            let tabID = tab.id
            coordinator.onNavigationError = { url, message in
                store.onNavigationError?(tabID, url, message)
            }
            coordinator.onNavigationSuccess = {
                store.onNavigationSuccess?(tabID)
            }
        }

        // Focus the child view on tab switch (not on every SwiftUI redraw)
        if container.currentTabID != tab.id {
            container.currentTabID = tab.id
            if container.window != nil {
                store.focusView(for: tab.id)
            } else {
                // View not in window yet (new window) — defer until added
                let tabID = tab.id
                container.pendingFocus = { store.focusView(for: tabID) }
            }
        }
    }
}

/// Container NSView that breaks the SwiftUI reentrant layout cycle,
/// identical in purpose to WebViewContainer.
class TabContentContainer: NSView {
    var currentTabID: UUID?
    var pendingFocus: (() -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil, let focus = pendingFocus {
            pendingFocus = nil
            DispatchQueue.main.async { focus() }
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

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        subviews.first?.frame = bounds
    }
}
