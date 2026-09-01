//
//  PaneHighlightOverlay.swift
//  Deepscape
//
//  The single source of truth for pane-border highlights — the accent outline drawn
//  around a pane by keyboard navigation (LeaderKeyManager) and by the split/close
//  context-menu preview (WindowController+SplitPreview). Both drive the same
//  `PaneHighlightOverlay`, so the geometry, the border view, and the panel lifecycle
//  live in one place with no drift between the two call sites.
//

import AppKit
import SwiftUI

enum PaneHighlightGeometry {
    /// The window's outer corner radius (matches the chrome's rounding).
    static let windowCornerRadius: CGFloat = 16

    /// Per-corner radii for a border tracing `paneFrame` inside `windowFrame` (both in
    /// screen coords, y-up). A corner that coincides with a window corner takes the
    /// window's radius so the border hugs the rounded window; an interior corner (one
    /// meeting a divider) takes the pane radius when rounded panes are enabled, else
    /// stays square. When the pane fills the window, all four corners round to the
    /// window radius — i.e. a whole-window highlight.
    static func cornerRadii(paneFrame: CGRect, windowFrame: CGRect) -> RectangleCornerRadii {
        let tol: CGFloat = 2
        func near(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) <= tol }
        let atLeft = near(paneFrame.minX, windowFrame.minX)
        let atRight = near(paneFrame.maxX, windowFrame.maxX)
        let atTop = near(paneFrame.maxY, windowFrame.maxY)      // screen y-up: top = maxY
        let atBottom = near(paneFrame.minY, windowFrame.minY)

        let interior: CGFloat = AppSettings.shared.roundedPaneCorners.boolValue ? PaneView.paneCornerRadius : 0
        func radius(_ vertical: Bool, _ horizontal: Bool) -> CGFloat {
            (vertical && horizontal) ? windowCornerRadius : interior
        }
        return RectangleCornerRadii(
            topLeading: radius(atTop, atLeft),
            bottomLeading: radius(atBottom, atLeft),
            bottomTrailing: radius(atBottom, atRight),
            topTrailing: radius(atTop, atRight)
        )
    }
}

/// The highlight border itself: a dark halo under the accent stroke, with independent
/// per-corner radii so it can match the window's rounded corners where they coincide
/// and stay square (or pane-rounded) at interior corners.
struct PaneBorderView: View {
    let radii: RectangleCornerRadii
    var borderWidth: CGFloat = 3

    var body: some View {
        ZStack {
            UnevenRoundedRectangle(cornerRadii: radii)
                .strokeBorder(Color.black, lineWidth: borderWidth * 2)
            UnevenRoundedRectangle(cornerRadii: radii)
                .strokeBorder(AppSettings.shared.themeColor("colors.selectionBg"), lineWidth: borderWidth)
        }
    }
}

/// An optional decoration drawn inside a pane highlight, on top of the border. Each
/// case is a distinct highlight "mode": today they preview the two split directions,
/// but the set is open — a future mode can annotate a highlight with something else
/// entirely (a drop target, a zoom hint, …) without touching the call sites, which
/// only pass a mode along.
enum PaneHighlightMode: String {
    case splitHorizontal   // horizontal split → a vertical divider down the middle
    case splitVertical     // vertical split → a horizontal divider across the middle

    /// The decoration this mode draws over the highlighted pane.
    @ViewBuilder var overlay: some View {
        switch self {
        case .splitHorizontal: DividerBar(orientation: .vertical)
        case .splitVertical:   DividerBar(orientation: .horizontal)
        }
    }
}

/// A center divider bar in the same style as `PaneBorderView` — accent fill under a
/// black outline — spanning the pane edge to edge along its long axis. A rendering
/// primitive for the split modes; not part of the public highlight vocabulary.
private struct DividerBar: View {
    enum Orientation { case vertical, horizontal }
    let orientation: Orientation
    var accentWidth: CGFloat = 3
    var outlineWidth: CGFloat = 1.5
    /// Clear space between each end of the bar's black outline and the frame border,
    /// sized to the frame border's black band so the two outlines read as separate.
    var endGap: CGFloat = 6

    var body: some View {
        let isVertical = orientation == .vertical
        // Square-capped: the black layer runs to `endGap` from the frame; the accent
        // is inset a further `outlineWidth` so the black wraps the ends too, matching
        // the outline along the sides.
        ZStack {
            bar(thickness: accentWidth + outlineWidth * 2, color: .black,
                isVertical: isVertical, endInset: endGap)
            bar(thickness: accentWidth, color: AppSettings.shared.themeColor("colors.selectionBg"),
                isVertical: isVertical, endInset: endGap + outlineWidth)
        }
    }

    private func bar(thickness: CGFloat, color: Color, isVertical: Bool, endInset: CGFloat) -> some View {
        Rectangle()
            .fill(color)
            .frame(width: isVertical ? thickness : nil,
                   height: isVertical ? nil : thickness)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(isVertical ? .vertical : .horizontal, endInset)
    }
}

/// A reusable floating overlay that draws a pane highlight — the accent border, plus
/// an optional `PaneHighlightMode` decoration — around a pane or a sub-region of it.
/// Owns a single borderless panel; callers just ask it to `show`/`hide`. Both keyboard
/// navigation and the context-menu split preview hold their own instance (with their
/// own panel level and fade behavior) instead of each managing panels and geometry.
final class PaneHighlightOverlay {
    /// Which of a group's window-relative rects to trace.
    enum Region { case pane, content }

    private let level: NSWindow.Level
    private let fadeOutDuration: TimeInterval
    private var panel: NSPanel?
    /// Bumped on every show/hide so a fade-out's completion can't order out a panel a
    /// later show has already revealed (the classic rapid-toggle inversion).
    private var generation = 0

    /// - Parameters:
    ///   - level: window level for the panel (e.g. above the window, below the menu).
    ///   - fadeOutDuration: 0 hides instantly (right for hover, which flips fast); a
    ///     small value fades out (right for navigation).
    init(level: NSWindow.Level, fadeOutDuration: TimeInterval = 0) {
        self.level = level
        self.fadeOutDuration = fadeOutDuration
    }

    /// Highlight `group`'s `region` (optionally with a mode decoration) in `window`.
    func show(group: TabGroup, region: Region = .pane,
              mode: PaneHighlightMode? = nil, in window: NSWindow) {
        let frameInWindow = region == .content ? group.contentFrameInWindow : group.frameInWindow
        guard frameInWindow != .zero else { hide(); return }
        show(screenFrame: window.convertToScreen(frameInWindow),
             windowFrame: window.frame, mode: mode)
    }

    /// Highlight an explicit screen-space rect within `windowFrame`. Lets a caller that
    /// already resolved the frame (e.g. navigation's `PaneTarget`) reuse the overlay.
    func show(screenFrame: CGRect, windowFrame: CGRect, mode: PaneHighlightMode? = nil) {
        let radii = PaneHighlightGeometry.cornerRadii(paneFrame: screenFrame, windowFrame: windowFrame)
        let content = ZStack {
            PaneBorderView(radii: radii)
            if let mode { mode.overlay }
        }
        generation += 1
        let panel = ensurePanel()
        panel.contentView = NSHostingView(rootView: content)
        panel.setFrame(screenFrame, display: true)
        // Cancel any in-flight fade-out so it can't keep animating this shown panel.
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0
            panel.animator().alphaValue = 1
        }
        panel.orderFront(nil)
    }

    func hide() {
        guard let panel, panel.alphaValue > 0 else { return }
        generation += 1
        guard fadeOutDuration > 0 else { panel.orderOut(nil); return }
        let token = generation
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = fadeOutDuration
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self, weak panel] in
            guard let self, self.generation == token else { return }
            panel?.orderOut(nil)
        })
    }

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }
        let p = NSPanel(contentRect: .zero,
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.level = level
        p.isOpaque = false
        p.backgroundColor = .clear
        p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .transient]
        p.hasShadow = false
        panel = p
        return p
    }
}
