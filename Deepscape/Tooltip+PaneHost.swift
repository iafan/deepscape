//
//  Tooltip+PaneHost.swift
//  Deepscape
//
//  Hosts a `TooltipBubble` pinned to a view's bottom-left corner — the in-view counterpart of
//  the floating `TooltipPanel`. An observable model feeds it, so the host lives as long as the
//  bubble shows and changes (new text, a new width cap) update it in place — which is what
//  lets a width change animate. Used for the browser pane's status bar (`WebViewContainer`).
//

import AppKit
import Combine
import SwiftUI

@MainActor
final class PaneTooltipModel: ObservableObject {
    @Published var text: String
    @Published var style: TooltipStyle

    init(text: String, style: TooltipStyle) {
        self.text = text
        self.style = style
    }
}

struct PaneTooltip: View {
    @ObservedObject var model: PaneTooltipModel

    /// Gap between the bubble and the host's left and bottom edges. Fixed rather than a
    /// parameter so every host (and the preview) matches; a host capping the bubble's width
    /// leaves the same gap on the right.
    static let inset: CGFloat = 12

    var body: some View {
        TooltipBubble(text: model.text, style: model.style)
            .padding([.leading, .bottom], Self.inset)
            // The host covers the whole view; the bubble keeps to its bottom-left corner, so
            // a width change grows it rightward from a fixed left edge.
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
    }
}

extension PaneTooltip {
    /// The pinned bubble's look: one line, so long text truncates at `maxWidth` rather than
    /// wrapping, with tighter padding than a hover tooltip to sit low over page content.
    static func style(maxWidth: CGFloat) -> TooltipStyle {
        var s = TooltipStyle()
        s.lineLimit = 1
        s.horizontalPadding = 8
        s.verticalPadding = 4
        s.maxWidth = maxWidth
        return s
    }

    /// How the bubble widens when its cap grows (the browser status bar's dwell expansion). Slow
    /// enough to watch the truncated line reveal itself as it grows.
    static let widenAnimation: Animation = .easeOut(duration: 0.3)
}

/// Hosts the view-covering `PaneTooltip` without taking mouse events, so content under the
/// transparent host (and under the bubble itself) stays hoverable and clickable.
final class PaneTooltipHostingView: NSHostingView<PaneTooltip> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

// MARK: - Preview

/// Toggles the bubble between a compact and a full-width cap with `widenAnimation`, to watch a
/// truncated line reveal itself as it grows.
private struct PaneTooltipPreview: View {
    private static let url = "https://www.example.com/marketing/campaigns/2026/q3/emea/product-launch/landing-page/index.html?utm_source=newsletter&utm_medium=email&utm_campaign=autumn-product-launch-emea-2026#section-pricing"

    @StateObject private var model = PaneTooltipModel(text: url, style: PaneTooltip.style(maxWidth: 240))
    @State private var expanded = false

    var body: some View {
        VStack(spacing: 0) {
            Button(expanded ? "Collapse" : "Expand") {
                expanded.toggle()
                withAnimation(PaneTooltip.widenAnimation) {
                    model.style = PaneTooltip.style(maxWidth: expanded ? 560 : 240)
                }
            }
            .padding()
            PaneTooltip(model: model)
                .frame(width: 600, height: 200)
                .background(Color(white: 0.22))
        }
        .preferredColorScheme(.dark)
    }
}

#Preview("Pane tooltip") {
    PaneTooltipPreview()
}
