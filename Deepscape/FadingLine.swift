//
//  FadingLine.swift
//  Deepscape
//
//  A solid bar that fades to transparent at both ends, shared by the split-pane divider
//  lines (PaneDivider) and the window-drag hover highlight (WindowDragStripBar) so both
//  fade their ends identically. Optionally punches regions out of the bar (the tab-pill
//  cutouts under the drag band).
//

import SwiftUI

/// A bar of `color` that fades to transparent over the last `fade` points at each end,
/// filling its frame along `axis`. Pass `holes` to punch interactive regions out of it
/// (e.g. the tab pills under the window-drag band).
///
/// Drawn with a `Canvas` even-odd fill rather than a SwiftUI gradient rectangle + mask:
/// the mask approach rendered correctly on macOS 26 but not earlier, where the punch-out
/// sub-paths failed to subtract. `CGContext`'s even-odd rule is deterministic across OS
/// versions, so both the fade and the cutouts are reliable.
struct FadingLine: View {
    enum Axis { case horizontal, vertical }

    var axis: Axis
    var color: Color
    /// Points over which each end fades to transparent (clamped so the two fades never overlap).
    var fade: CGFloat = 24
    /// Regions to subtract from the bar, in the bar's own (top-left origin) coordinate space.
    var holes: [DragStripCutout] = []

    var body: some View {
        Canvas { ctx, size in
            let length = axis == .horizontal ? size.width : size.height
            var path = Path()
            path.addRect(CGRect(origin: .zero, size: size))
            for hole in holes { hole.addPath(to: &path) }
            ctx.fill(
                path,
                with: .linearGradient(
                    Gradient(stops: Self.stops(color: color, length: length, fade: fade)),
                    startPoint: .zero,
                    endPoint: axis == .horizontal ? CGPoint(x: size.width, y: 0)
                                                  : CGPoint(x: 0, y: size.height)
                ),
                style: HolePunchedBand.fillStyle
            )
        }
    }

    /// Gradient stops for `color` fading to clear over the last `fade` points at each end
    /// (clamped so the two fades never overlap).
    static func stops(color: Color, length: CGFloat, fade: CGFloat) -> [Gradient.Stop] {
        let f = length > 0 ? min(fade / length, 0.5) : 0
        return [
            .init(color: .clear, location: 0),
            .init(color: color, location: f),
            .init(color: color, location: 1 - f),
            .init(color: .clear, location: 1),
        ]
    }
}

#Preview("FadingLine") {
    VStack(spacing: 32) {
        // Horizontal, plain — like a wide divider / hover bar.
        FadingLine(axis: .horizontal, color: .accentColor)
            .frame(height: 4)

        // Horizontal with pill cutouts punched out — like the window-drag hover bar.
        FadingLine(
            axis: .horizontal,
            color: .accentColor,
            holes: [
                DragStripCutout(rect: CGRect(x: 80, y: -8, width: 90, height: 20), cornerRadius: 10),
                DragStripCutout(rect: CGRect(x: 200, y: -8, width: 90, height: 20), cornerRadius: 10),
            ]
        )
        .frame(height: 4)

        // Vertical, plain — like a tall split-pane divider line.
        FadingLine(axis: .vertical, color: .accentColor)
            .frame(width: 2, height: 200)
    }
    .padding(40)
    .frame(width: 420)
    .background(Color(white: 0.12))
}
