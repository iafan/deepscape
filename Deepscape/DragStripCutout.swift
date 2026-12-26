//
//  DragStripCutout.swift
//  Deepscape
//
//  The shared vocabulary for window-drag cutouts: a small, dependency-free value type and
//  its SwiftUI preference key. Producers publish cutouts — the tab strip (`TabBar`) for its
//  pills, and any control under the window's top edge via `.titleBarInteractive`; the
//  consumer (`WindowDragView`) punches them out of the drag band so hover and clicks reach
//  the control beneath. It lives in its own file (rather than with either side) so it can be
//  shared by both the app and the DeepscapePreview target without pulling the window stack in.
//

import SwiftUI

/// One interactive region within the window-drag band: its rect (in the shared "windowContent"
/// space) and the corner radius of its shape, so the cutout matches the control it exposes — a
/// capsule tab (radius = half its shorter side), a rounded address field, or a near-square nav
/// button. Hit-testing and the drawn cutout share this radius.
/// Any control that can surface under the window's top edge declares one via
/// `.titleBarInteractive(cornerRadius:)`; the strip knows nothing about who published it.
struct DragStripCutout: Equatable {
    var rect: CGRect
    var cornerRadius: CGFloat
    /// The region stays part of the drag band — a press that moves drags the window — but a
    /// click in it is forwarded to the control as soon as the button lifts, without waiting out
    /// a possible double-click. False for a region punched out of the band entirely.
    var dragsWindow = false
    /// The control has a context menu of its own, so right-clicks go to it. Elsewhere the strip
    /// keeps them for the window menu, even over a region punched out for other events.
    var hasContextMenu = false
}

/// Interactive-region cutouts published by controls under the window's top edge (via
/// `.titleBarInteractive`), aggregated across the whole window in the shared "windowContent"
/// space. The drag overlay punches each one out of its band so hover and clicks reach the
/// control, or only speeds up its clicks (`DragStripCutout.dragsWindow`); cutouts away from the
/// top band are clipped away by the overlay.
struct DragStripCutoutPreference: PreferenceKey {
    static var defaultValue: [DragStripCutout] = []
    static func reduce(value: inout [DragStripCutout], nextValue: () -> [DragStripCutout]) {
        value.append(contentsOf: nextValue())
    }
}

// MARK: - Shared cutout geometry

// The hit-test and shape math for a cutout live here (rather than with either consumer) so the
// window-drag band and the tab-drag overlay punch out identical rounded rects, and so the
// previewable `TabBar` can use them without pulling the window stack in.

extension DragStripCutout {
    /// The corner radius actually drawn/hit-tested — clamped to half the shorter side, so a
    /// large radius yields a capsule and never over-rounds a small control.
    var effectiveRadius: CGFloat { min(cornerRadius, min(rect.width, rect.height) / 2) }

    /// Append this cutout's rounded rect to `path` (a no-op for a degenerate rect). Shared by
    /// the band shape and the hover highlight so both draw the identical cutout.
    func addPath(to path: inout Path) {
        guard rect.width > 0, rect.height > 0 else { return }
        let r = effectiveRadius
        path.addRoundedRect(in: rect, cornerSize: CGSize(width: r, height: r))
    }

    /// Whether `point` lies inside the cutout's rounded rect. Shared by the drag views'
    /// hit-testing and mirrors what `addPath` draws, so the transparent region and the visible
    /// cutout coincide.
    func contains(_ point: CGPoint) -> Bool {
        guard rect.width > 0, rect.height > 0, rect.contains(point) else { return false }
        let r = effectiveRadius
        // Nearest point on the rect inset by r (the rounded rect's straight core); within r of it ⇒ in.
        let cx = min(max(point.x, rect.minX + r), rect.maxX - r)
        let cy = min(max(point.y, rect.minY + r), rect.maxY - r)
        let dx = point.x - cx, dy = point.y - cy
        return dx * dx + dy * dy <= r * r
    }
}
