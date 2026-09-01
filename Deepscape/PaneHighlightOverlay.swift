//
//  PaneHighlightOverlay.swift
//  Deepscape
//
//  The single source of truth for pane-border highlights — the accent outline drawn
//  around a pane by keyboard navigation (LeaderKeyManager) and by the split/close
//  context-menu preview (WindowController+SplitPreview). Keeping the corner geometry
//  and the border view here means every highlight hugs the window's rounded corners
//  identically, with no drift between the two call sites.
//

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
