//
//  PaneHighlightMode.swift
//  Deepscape
//
//  What a pane highlight draws inside its border: the lines of a split about to be made, the
//  panes of one being changed, or a label. Dumb views: geometry and colors are passed in.
//  `PaneHighlightOverlay` places them on screen.
//

import SwiftUI

/// An optional decoration drawn inside a pane highlight, on top of the border. Each
/// case is a distinct highlight "mode" — a split or swap a menu item previews, or a
/// centered label (the display number the window-resize gesture shows on every other
/// display) — and the set is open: a new mode annotates a highlight without touching the
/// call sites, which only pass a mode along.
enum PaneHighlightMode {
    case splitHorizontal   // horizontal split → a vertical divider down the middle
    case splitVertical     // vertical split → a horizontal divider across the middle
    /// Panes along a split's axis, sized by `ratios`, with a bar at each divider and
    /// the pane at `added`, if any, tinted.
    case panes(PaneOrientation, ratios: [Double], added: Int? = nil)
    /// Two panes about to swap places: `panes` for the pair, with arrows across the line
    /// where they meet.
    case swap(PaneOrientation, ratios: [Double])
    case label(String)     // a short text centered in the frame

    /// The split modes by name, as a menu item's `highlightMode` names them. The modes that
    /// carry values have no name.
    init?(rawValue: String) {
        switch rawValue {
        case "splitHorizontal": self = .splitHorizontal
        case "splitVertical": self = .splitVertical
        default: return nil
        }
    }

    /// The decoration this mode draws over the highlighted pane, in the same colors as
    /// the border it sits inside. `radii` are that border's.
    @ViewBuilder func overlay(radii: RectangleCornerRadii, outlineColor: Color, accentColor: Color) -> some View {
        switch self {
        case .splitHorizontal:
            DividerBar(orientation: .vertical, outlineColor: outlineColor, accentColor: accentColor)
        case .splitVertical:
            DividerBar(orientation: .horizontal, outlineColor: outlineColor, accentColor: accentColor)
        case .panes(let orientation, let ratios, let added):
            PaneSlotsView(orientation: orientation, ratios: ratios, added: added, frameRadii: radii,
                          outlineColor: outlineColor, accentColor: accentColor)
        case .swap(let orientation, let ratios):
            SwapView(orientation: orientation, ratios: ratios,
                     outlineColor: outlineColor, accentColor: accentColor)
        case .label(let text):
            Text(text)
                .font(.system(size: 44, weight: .bold, design: .rounded))
                .foregroundStyle(accentColor)
                .shadow(color: outlineColor, radius: 1)
        }
    }
}

/// A center divider bar in the same style as `PaneBorderView` — an `accentColor` fill
/// under an `outlineColor` outline — spanning the pane edge to edge along its long axis.
/// A dumb rendering primitive for the split modes; both colors are passed in.
private struct DividerBar: View {
    enum Orientation { case vertical, horizontal }
    let orientation: Orientation
    let outlineColor: Color
    let accentColor: Color
    var accentWidth: CGFloat = 3
    var outlineWidth: CGFloat = 1.5
    /// Clear space between each end of the bar's outline and the frame border, sized to
    /// the frame border's outline band so the two outlines read as separate.
    var endGap: CGFloat = 6

    var body: some View {
        let isVertical = orientation == .vertical
        // Square-capped: the outline layer runs to `endGap` from the frame; the accent
        // is inset a further `outlineWidth` so the outline wraps the ends too, matching
        // it along the sides.
        ZStack {
            bar(thickness: accentWidth + outlineWidth * 2, color: outlineColor,
                isVertical: isVertical, endInset: endGap)
            bar(thickness: accentWidth, color: accentColor,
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

/// Draws where a split's dividers fall for the given ratios, laid out as `RatioSplitView`
/// lays out the panes themselves, and tints one pane.
private struct PaneSlotsView: View {
    let orientation: PaneOrientation
    let ratios: [Double]
    var added: Int? = nil
    /// The corners of the frame around the area, which the tint follows.
    var frameRadii = RectangleCornerRadii()
    let outlineColor: Color
    let accentColor: Color

    /// Wide enough for the bar with its outline.
    private let barSpan: CGFloat = 6
    /// How far the tint stays from the edge of the area and from the middle of a divider. Both
    /// leave the clearance a bar's ends have from the frame (see `DividerBar.endGap`).
    private let tintFrameInset: CGFloat = 7.5
    private let tintBarInset: CGFloat = 6

    var body: some View {
        GeometryReader { geo in
            let horizontal = orientation == .horizontal
            let length = horizontal ? geo.size.width : geo.size.height
            let gap = PaneDivider.splitThickness
            let available = max(length - gap * CGFloat(max(ratios.count - 1, 0)), 0)
            // Where the pane at `index` starts along the axis.
            let start: (Int) -> CGFloat = { index in
                CGFloat(ratios[..<index].reduce(0, +)) * available + gap * CGFloat(index)
            }

            ZStack(alignment: .topLeading) {
                if let added, ratios.indices.contains(added) {
                    let from = added == 0 ? tintFrameInset : start(added) - gap / 2 + tintBarInset
                    let to = added == ratios.count - 1
                        ? length - tintFrameInset : start(added + 1) - gap / 2 - tintBarInset
                    let size = max(to - from, 0)
                    let breadth = max((horizontal ? geo.size.height : geo.size.width) - tintFrameInset * 2, 0)
                    UnevenRoundedRectangle(cornerRadii: tintRadii(added))
                        .fill(accentColor.opacity(0.2))
                        .frame(width: horizontal ? size : breadth, height: horizontal ? breadth : size)
                        .offset(x: horizontal ? from : tintFrameInset, y: horizontal ? tintFrameInset : from)
                }
                ForEach(Array(ratios.indices.dropFirst()), id: \.self) { index in
                    let origin = start(index) - gap / 2 - barSpan / 2
                    DividerBar(orientation: horizontal ? .vertical : .horizontal,
                               outlineColor: outlineColor, accentColor: accentColor)
                        .frame(width: horizontal ? barSpan : geo.size.width,
                               height: horizontal ? geo.size.height : barSpan)
                        .offset(x: horizontal ? origin : 0, y: horizontal ? 0 : origin)
                }
            }
        }
    }

    /// Concentric with the frame at the corners the pane shares with it, square elsewhere.
    private func tintRadii(_ added: Int) -> RectangleCornerRadii {
        let horizontal = orientation == .horizontal
        let isFirst = added == 0
        let isLast = added == ratios.count - 1
        func radius(_ frameRadius: CGFloat, _ sharesCorner: Bool) -> CGFloat {
            sharesCorner ? max(frameRadius - tintFrameInset, 0) : 0
        }
        return RectangleCornerRadii(
            topLeading: radius(frameRadii.topLeading, isFirst),
            bottomLeading: radius(frameRadii.bottomLeading, horizontal ? isFirst : isLast),
            bottomTrailing: radius(frameRadii.bottomTrailing, isLast),
            topTrailing: radius(frameRadii.topTrailing, horizontal ? isLast : isFirst)
        )
    }
}

/// The line where two panes meet, broken by a pair of arrows pointing the ways they'll move.
private struct SwapView: View {
    let orientation: PaneOrientation
    let ratios: [Double]
    let outlineColor: Color
    let accentColor: Color
    /// The same widths as `PaneBorderView` and `DividerBar`, so the arrows match the frame.
    var accentWidth: CGFloat = 3
    var outlineWidth: CGFloat = 1.5

    var body: some View {
        GeometryReader { geo in
            let horizontal = orientation == .horizontal
            let length = horizontal ? geo.size.width : geo.size.height
            let size = min(56, min(geo.size.width, geo.size.height) * 0.5)
            // Kept clear of the frame when one pane is a sliver.
            let inset = size / 2 + 12
            let center = min(max(length * CGFloat(ratios.first ?? 0.5), inset), max(length - inset, inset))
            let position = CGPoint(x: horizontal ? center : geo.size.width / 2,
                                   y: horizontal ? geo.size.height / 2 : center)

            PaneSlotsView(orientation: orientation, ratios: ratios,
                          outlineColor: outlineColor, accentColor: accentColor)
                .overlay {
                    // An opaque fill: the default foreground is translucent and leaves a trace.
                    Rectangle()
                        .fill(.black)
                        .frame(width: size + 4, height: size + 4)
                        .position(position)
                        .blendMode(.destinationOut)
                }
                .compositingGroup()
            ZStack {
                arrows(width: accentWidth + outlineWidth * 2, color: outlineColor)
                arrows(width: accentWidth, color: accentColor)
            }
            .frame(width: size, height: size * 0.7)
            .rotationEffect(horizontal ? .zero : .degrees(90))
            .position(position)
        }
    }

    private func arrows(width: CGFloat, color: Color) -> some View {
        SwapArrows().stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
    }
}

/// Two arrows, one above the other: the upper pointing left, the lower pointing right.
private struct SwapArrows: Shape {
    func path(in rect: CGRect) -> Path {
        let head = rect.height * 0.25
        var path = Path()
        func arrow(y: CGFloat, from tail: CGFloat, to tip: CGFloat) {
            let back = tip > tail ? tip - head : tip + head
            path.move(to: CGPoint(x: tail, y: y))
            path.addLine(to: CGPoint(x: tip, y: y))
            path.move(to: CGPoint(x: back, y: y - head))
            path.addLine(to: CGPoint(x: tip, y: y))
            path.addLine(to: CGPoint(x: back, y: y + head))
        }
        arrow(y: rect.minY + head, from: rect.maxX, to: rect.minX)
        arrow(y: rect.maxY - head, from: rect.minX, to: rect.maxX)
        return path
    }
}
