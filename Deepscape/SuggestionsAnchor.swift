//
//  SuggestionsAnchor.swift
//  Deepscape
//
//  Floats a dropdown under a text field, for the URL bar's history (`URLBarView`) and the tab
//  type selector's app search (`AppSearchField`).
//

import AppKit
import SwiftUI

/// Hosts a text field's dropdown in a borderless child panel anchored under the field. A
/// SwiftUI overlay wouldn't do: the dropdown must float above a `WKWebView` beside the field's
/// own view, which an overlay renders behind, and reach past its pane's edges. Set as the
/// field's background, this invisible view measures the field's on-screen frame and drives the
/// panel (positioned, sized, shown/hidden) hosting `content`.
struct SuggestionsAnchor<Content: View>: NSViewRepresentable {
    var isVisible: Bool
    /// How long the popup takes to fade in; zero shows it at once.
    var fadeIn: TimeInterval = 0
    /// A mouse-down landed on the field while the popup is showing.
    var onFieldMouseDown: () -> Void = {}
    @ViewBuilder var content: Content

    func makeNSView(context: Context) -> SuggestionsAnchorView {
        let view = SuggestionsAnchorView()
        let coordinator = context.coordinator
        coordinator.anchor = view
        view.onLeaveWindow = { [weak coordinator] in coordinator?.hide() }
        return view
    }

    func updateNSView(_ nsView: SuggestionsAnchorView, context: Context) {
        let coordinator = context.coordinator
        coordinator.content = content
        coordinator.isVisible = isVisible
        coordinator.fadeIn = fadeIn
        coordinator.onFieldMouseDown = onFieldMouseDown
        // Defer so the field has a settled frame (and window) this render pass.
        DispatchQueue.main.async { coordinator.sync() }
    }

    static func dismantleNSView(_ nsView: SuggestionsAnchorView, coordinator: Coordinator) {
        coordinator.teardown()
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    /// Owns the child panel and its SwiftUI host, and keeps both in step with the anchor.
    final class Coordinator {
        weak var anchor: NSView?
        var content: Content?
        var isVisible = false
        var fadeIn: TimeInterval = 0
        var onFieldMouseDown: () -> Void = {}

        private var panel: NSPanel?
        private var host: NSHostingController<Content>?
        /// Watches for mouse-downs on the field while the panel is shown. A local monitor only
        /// observes the click, leaving caret placement and drag selection to the field editor.
        private var mouseMonitor: Any?

        /// Show + position the panel (refreshing its content), or hide it.
        func sync() {
            guard isVisible, let content, let anchor, let window = anchor.window else {
                hide()
                return
            }
            let (panel, host) = ensurePanel(content)
            host.rootView = content

            // Field frame → screen coords, so the panel drops directly under the field and
            // matches its width.
            let inWindow = anchor.convert(anchor.bounds, to: nil)
            let onScreen = window.convertToScreen(inWindow)
            let fittingHeight = host.view.fittingSize.height
            let gap: CGFloat = 4
            panel.setFrame(NSRect(x: onScreen.minX, y: onScreen.minY - fittingHeight - gap,
                                  width: onScreen.width, height: fittingHeight),
                           display: true)

            if panel.parent == nil {
                panel.alphaValue = fadeIn > 0 ? 0 : 1
                window.addChildWindow(panel, ordered: .above)
                if fadeIn > 0 {
                    NSAnimationContext.runAnimationGroup { context in
                        context.duration = fadeIn
                        context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                        panel.animator().alphaValue = 1
                    }
                }
            }
            panel.orderFront(nil)
            // The system shapes the shadow from what the panel has drawn. Deferred until SwiftUI
            // has drawn this content, or it could keep the outline of a longer or shorter list.
            DispatchQueue.main.async { [weak panel] in panel?.invalidateShadow() }
            installMouseMonitor()
        }

        private func installMouseMonitor() {
            guard mouseMonitor == nil else { return }
            mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                // The anchor fills the field's background, so its bounds are the field's pill.
                if let self, let anchor = self.anchor, event.window === anchor.window,
                   anchor.bounds.contains(anchor.convert(event.locationInWindow, from: nil)) {
                    // Deferred so the click reaches the field editor before the state change.
                    DispatchQueue.main.async { self.onFieldMouseDown() }
                }
                return event
            }
        }

        private func removeMouseMonitor() {
            guard let mouseMonitor else { return }
            NSEvent.removeMonitor(mouseMonitor)
            self.mouseMonitor = nil
        }

        private func ensurePanel(_ content: Content) -> (NSPanel, NSHostingController<Content>) {
            if let panel, let host { return (panel, host) }
            let controller = NSHostingController(rootView: content)
            controller.view.wantsLayer = true
            controller.view.layer?.backgroundColor = .clear

            // Borderless + nonactivating so it floats above web content without stealing key
            // focus from the field (the user keeps typing / arrowing).
            let panel = NSPanel(contentRect: .zero,
                                styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: true)
            panel.isFloatingPanel = true
            panel.hidesOnDeactivate = false
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.contentViewController = controller
            self.panel = panel
            self.host = controller
            return (panel, controller)
        }

        func hide() {
            removeMouseMonitor()
            guard let panel else { return }
            panel.parent?.removeChildWindow(panel)
            panel.orderOut(nil)
        }

        func teardown() {
            isVisible = false
            hide()
            panel = nil
            host = nil
        }
    }
}

/// Reports leaving its window: a field whose tab is switched away stays alive outside any
/// window, where SwiftUI may not update it to hide its panel.
final class SuggestionsAnchorView: NSView {
    var onLeaveWindow: () -> Void = {}

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { onLeaveWindow() }
    }
}
