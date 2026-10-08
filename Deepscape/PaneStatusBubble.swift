//
//  PaneStatusBubble.swift
//  Deepscape
//
//  A pane's status bar: a `PaneTooltip` bubble pinned to the bottom-left of a host view,
//  showing a hovered link's address the way Safari and Chrome do. Owns the bubble's hosting,
//  its width cap and the dwell that widens it, so every pane that shows one — a browser pane
//  (`WebViewContainer`) and a terminal (`TerminalHostView`) — behaves the same.
//

import AppKit
import SwiftUI

@MainActor
final class PaneStatusBubble {
    /// Text-width cap of a freshly shown bubble. It widens to the full pane once the same text
    /// has shown for `expandDelay` (see `show`), matching Chromium's status bubble: skimming
    /// across links keeps it compact, dwelling on one reveals the whole URL.
    private static let collapsedWidth: CGFloat = 400
    private static let expandDelay: TimeInterval = 1.5

    /// The view the bubble floats over. Its covering host is transparent and takes no events,
    /// so the content beneath stays visible and interactive.
    private weak var host: NSView?
    private var overlay: PassthroughHostingView<PaneTooltip>?
    /// The shown bubble's text and style; updated in place so width changes can animate.
    private var model: PaneTooltipModel?

    /// The text showing, or nil while the bubble is hidden.
    private(set) var text: String?
    /// Whether the bubble has widened to the pane. Sticky while any text shows — later hovers
    /// stay wide — and reset when the bubble closes.
    private var expanded = false
    private var expandWork: DispatchWorkItem?

    init(host: NSView) {
        self.host = host
    }

    /// Show `text` (nil or empty hides the bubble). Each new text restarts the dwell timer, so
    /// only text left undisturbed for `expandDelay` widens the bubble (animated); hiding it
    /// cancels the timer and collapses it.
    func show(_ text: String?) {
        let text = text?.isEmpty == false ? text : nil
        guard text != self.text else { return }
        self.text = text

        expandWork?.cancel()
        expandWork = nil
        if text == nil {
            expanded = false
        } else if !expanded {
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.text != nil else { return }
                self.expandWork = nil
                self.expanded = true
                withAnimation(PaneTooltip.widenAnimation) {
                    self.model?.style = self.style()
                }
            }
            expandWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.expandDelay, execute: work)
        }
        updateOverlay()
    }

    /// Follow the host's size; call from the host's `layout()`. Not animated, so the bubble
    /// tracks a split drag rather than trailing behind it.
    func layout() {
        guard let host, let overlay, let model else { return }
        overlay.frame = host.bounds
        let style = style()
        if model.style.maxWidth != style.maxWidth { model.style = style }
    }

    /// Text capped at `collapsedWidth` until expanded, and always at the pane's width less
    /// `PaneTooltip.inset` on each side.
    private func style() -> TooltipStyle {
        var style = PaneTooltip.style(maxWidth: 0)
        let width = host?.bounds.width ?? 0
        let paneCap = width - PaneTooltip.inset * 2 - style.horizontalPadding * 2
        style.maxWidth = max(0, expanded ? paneCap : min(Self.collapsedWidth, paneCap))
        return style
    }

    /// Shows, updates or removes the bubble to match `text`. A showing bubble keeps its host
    /// and model, so a new text or style changes it in place.
    private func updateOverlay() {
        guard let text, let host else {
            overlay?.removeFromSuperview()
            overlay = nil
            model = nil
            return
        }
        if let model {
            model.text = text
            model.style = style()
            return
        }
        let model = PaneTooltipModel(text: text, style: style())
        let overlay = PassthroughHostingView(rootView: PaneTooltip(model: model))
        overlay.frame = host.bounds
        host.addSubview(overlay)   // topmost when shown; a cover the host adds later wins
        self.overlay = overlay
        self.model = model
    }
}
